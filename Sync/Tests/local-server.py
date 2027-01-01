#!/usr/bin/env python3
"""Answers the app's requests from a local Postgres, the way Supabase's API would. For tests only.

    python3 local-server.py 'postgresql://postgres@127.0.0.1:5432/keepsake' [port]

It trusts whatever account a request names, and signs anyone in with the code 123456, so never point it at a real
database or open it to a network. Links in emails behave as they do with Supabase's own sign-in server, which
Sync/Tests/sign-in-links.py can ask the same questions. Nothing is mailed: /mail/<address> shows the newest link.
"""
import base64, hashlib, json, re, secrets, socketserver, subprocess, sys, time, uuid
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, quote, urlencode, urlsplit

DATABASE = sys.argv[1]
PORT = int(sys.argv[2]) if len(sys.argv) > 2 else 5480


def quoted(value):
    return "'" + str(value).replace("'", "''") + "'"


def psql(sql):
    return subprocess.run(["psql", DATABASE, "-XqAt", "-v", "ON_ERROR_STOP=1", "-v", "VERBOSITY=verbose"],
                          input=sql, capture_output=True, text=True)


def packed(value):
    return base64.urlsafe_b64encode(json.dumps(value).encode()).decode().rstrip("=")


def claimed(token):
    payload = token.split(".")[1]
    return json.loads(base64.urlsafe_b64decode(payload + "=" * (-len(payload) % 4)))


def user(email):
    return {"id": str(uuid.uuid5(uuid.NAMESPACE_DNS, email)), "aud": "authenticated", "role": "authenticated", "email": email,
            "app_metadata": {}, "user_metadata": {}, "identities": [],
            "created_at": "2026-01-01T00:00:00Z", "updated_at": "2026-01-01T00:00:00Z"}


def session(email):
    """Ends after two minutes, so a test also sees it renewed. The renewal token is the address itself."""
    ends = int(time.time()) + 120
    token = ".".join([packed({"alg": "none"}), packed({"sub": user(email)["id"], "email": email, "exp": ends}), "test"])
    return {"access_token": token, "token_type": "bearer", "expires_in": 120, "expires_at": ends,
            "refresh_token": email, "user": user(email)}


# One link for an address at a time. An opened one leaves a code for whoever holds the secret behind its challenge.
ALLOWED, SITE = "keepsake://sign-in", "http://localhost:3000"
links, asked, codes = {}, {}, {}


def sign_up(email):
    person = user(email)
    psql(f"insert into auth.users(id, email) values ({quoted(person['id'])}, {quoted(email)}) on conflict do nothing;")


def send_link(email, challenge, redirect):
    known = psql(f"select 1 from auth.users where email = {quoted(email)};").stdout.strip()
    links[email] = {"hash": "pkce_" + secrets.token_hex(28), "type": "magiclink" if known else "signup",
                    "redirect": redirect if redirect == ALLOWED else SITE}
    asked[email] = challenge


def used_up(hash, kind):
    """The address a link is for, which also uses it up. Nobody for a used, replaced or made-up one."""
    for email, link in list(links.items()):
        if link["hash"] == hash and kind in (link["type"], "email"):
            return links.pop(email) and email


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        url = urlsplit(self.path)
        query = {key: values[0] for key, values in parse_qs(url.query).items()}
        if url.path.startswith("/mail/"):
            link = links.get(url.path.removeprefix("/mail/"))
            if not link:
                return self.reply(404, {"message": "no link"})
            return self.reply(200, f"http://127.0.0.1:{PORT}/auth/v1/verify?token={link['hash']}&type={link['type']}&redirect_to={quote(link['redirect'], safe=':/')}")
        if url.path == "/auth/v1/verify":
            redirect = query.get("redirect_to") if query.get("redirect_to") == ALLOWED else SITE
            email = used_up(query.get("token"), query.get("type"))
            if not email:
                wrong = urlencode({"error": "access_denied", "error_code": "otp_expired", "error_description": "Email link is invalid or has expired"})
                return self.reply(303, None, f"{redirect}?{wrong}#{wrong}")
            sign_up(email)
            code = str(uuid.uuid4())
            codes[code] = (email, asked[email])
            return self.reply(303, None, f"{redirect}?code={code}")
        if self.path.startswith("/auth/v1/user"):
            return self.reply(200, user(claimed(self.headers["Authorization"])["email"]))
        self.reply(404, {"message": "not found"})

    def sign_in(self, step, body):
        query = parse_qs(urlsplit(self.path).query)
        if step == "otp":
            send_link(body["email"], body.get("code_challenge"), query.get("redirect_to", [None])[0])
            return self.reply(200, {})
        if step == "verify":
            email = used_up(body["token_hash"], body["type"]) if "token_hash" in body else body["token"] == "123456" and body["email"]
            if not email:
                return self.reply(403, {"code": "otp_expired", "message": "Email link is invalid or has expired"})
            sign_up(email)
            return self.reply(200, session(email))
        if step == "token" and query["grant_type"] == ["pkce"]:
            if not body.get("code_verifier"):
                return self.reply(400, {"code": "validation_failed", "message": "both auth code and code verifier should be non-empty"})
            if body["auth_code"] not in codes:
                return self.reply(404, {"code": "flow_state_not_found", "message": "no valid flow state found"})
            email, challenge = codes[body["auth_code"]]
            if base64.urlsafe_b64encode(hashlib.sha256(body["code_verifier"].encode()).digest()).decode().rstrip("=") != challenge:
                return self.reply(400, {"code": "bad_code_verifier", "message": "code challenge does not match previously saved code verifier"})
            del codes[body["auth_code"]]
            return self.reply(200, session(email))
        if step == "token":
            return self.reply(200, session(body["refresh_token"]))
        if step == "logout":
            return self.reply(204, None)
        self.reply(404, {"message": "not found"})

    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers["Content-Length"] or 0)) or "{}")
        path = self.path.split("?")[0]
        name = path.rsplit("/", 1)[-1]
        if path.startswith("/auth/v1/"):
            return self.sign_in(name, body)
        claims = claimed(self.headers["Authorization"])
        if claims.get("exp", time.time() + 1) < time.time():
            return self.reply(401, {"code": "PGRST301", "message": "JWT expired"})
        account = claims["sub"]

        # Like the real API: the function must exist with exactly these argument names, defaults aside.
        found = psql(f"""select json_agg(json_build_object('names', coalesce(proargnames, '{{}}'), 'defaults', pronargdefaults,
            'types', (select coalesce(json_agg(t::regtype::text order by n), '[]') from unnest(proargtypes) with ordinality a(t, n))))
            from pg_proc where pronamespace = 'public'::regnamespace and proname = {quoted(name)};""")
        for function in json.loads(found.stdout.strip() or "[]"):
            types = dict(zip(function["names"], function["types"]))
            required = function["names"][:len(function["names"]) - function["defaults"]]
            if set(body) <= set(types) and set(required) <= set(body):
                break
        else:
            return self.reply(404, {"code": "PGRST202", "message": "no such function"})

        arguments = ", ".join(f"{key} => a.{key}" for key in body)
        source = f" from json_to_record({quoted(json.dumps(body))}) as a({', '.join(f'{k} {types[k]}' for k in body)})" if body else ""
        claims = quoted(json.dumps({"sub": account, "role": "authenticated"}))
        result = psql(f"""begin; select set_config('request.jwt.claims', {claims}, true) \\g /dev/null
            set local role authenticated; select public.{name}({arguments}){source}; commit;""")
        if result.returncode == 0:
            return self.reply(200, json.loads(result.stdout))
        error = re.search(r"ERROR:\s+(\w{5}): (.*)", result.stderr)
        self.reply(403 if error and error[1] == "42501" else 400,
                   {"code": error[1] if error else None, "message": error[2] if error else result.stderr})

    def reply(self, status, body, location=None):
        data = b"" if body is None else json.dumps(body).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        if location:
            self.send_header("Location", location)
        if self.path.startswith("/auth/v1/"):
            self.send_header("X-Supabase-Api-Version", "2024-01-01")  # the real one says so, and errors depend on it
        self.end_headers()
        self.wfile.write(data)

    def log_message(self, *_):
        pass


class LocalServer(ThreadingHTTPServer):
    def server_bind(self):
        """Python's own version first looks up this computer's name, which can take a Mac forty seconds."""
        socketserver.TCPServer.server_bind(self)
        self.server_name, self.server_port = "127.0.0.1", PORT


server = LocalServer(("127.0.0.1", PORT), Handler)
print(f"Listening on http://127.0.0.1:{PORT}", flush=True)
server.serve_forever()
