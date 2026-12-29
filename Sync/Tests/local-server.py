#!/usr/bin/env python3
"""Answers the app's requests from a local Postgres, the way Supabase's API would. For tests only.

    python3 local-server.py 'postgresql://postgres@127.0.0.1:5432/keepsake'

It trusts whatever account a request names, so never point it at a real database or open it to a network.
"""
import base64, json, re, subprocess, sys
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

DATABASE = sys.argv[1]


def quoted(value):
    return "'" + str(value).replace("'", "''") + "'"


def psql(sql):
    return subprocess.run(["psql", DATABASE, "-XqAt", "-v", "ON_ERROR_STOP=1", "-v", "VERBOSITY=verbose"],
                          input=sql, capture_output=True, text=True)


class Handler(BaseHTTPRequestHandler):
    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        name = self.path.rsplit("/", 1)[-1]
        payload = self.headers["Authorization"].split(".")[1]
        account = json.loads(base64.urlsafe_b64decode(payload + "=" * (-len(payload) % 4)))["sub"]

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

    def reply(self, status, body):
        data = json.dumps(body).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def log_message(self, *_):
        pass


print("Listening on http://127.0.0.1:5480", flush=True)
ThreadingHTTPServer(("127.0.0.1", 5480), Handler).serve_forever()
