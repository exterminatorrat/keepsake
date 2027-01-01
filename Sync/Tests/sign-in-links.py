#!/usr/bin/env python3
"""What a sign-in link does when it is opened, copied, used twice or opened elsewhere. The app is built on these answers.

    python3 sign-in-links.py http://127.0.0.1:5480/auth/v1 'curl -s http://127.0.0.1:5480/mail/%s'

The second argument prints the newest link for an address. Against local-server.py that is the command above. The answers
were first taken from Supabase's own sign-in server (github.com/supabase/auth, 95779f4) run on one computer, where the
command reads the link out of the mail it sent. Never run it against a real project: it asks for a lot of emails.
"""
import base64, hashlib, html, json, secrets, subprocess, sys, time, urllib.error, urllib.request
from urllib.parse import parse_qs, quote, urlsplit

SERVER, NEWEST = sys.argv[1], sys.argv[2]
failed = 0


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *_):
        return None


def call(method, address, body=None):
    request = urllib.request.Request(address, method=method, data=None if body is None else json.dumps(body).encode(),
                                     headers={"Content-Type": "application/json", "X-Supabase-Api-Version": "2024-01-01"})
    try:
        answer = urllib.request.build_opener(NoRedirect).open(request)
    except urllib.error.HTTPError as error:
        answer = error
    text = answer.read().decode()
    return answer.status, answer.headers.get("Location") or "", json.loads(text) if text.startswith("{") else {}


def ask(email, redirect="keepsake://sign-in"):
    """The secret this phone keeps, and the link in the email."""
    secret = secrets.token_urlsafe(48)
    challenge = base64.urlsafe_b64encode(hashlib.sha256(secret.encode()).digest()).decode().rstrip("=")
    status, _, answer = call("POST", f"{SERVER}/otp?redirect_to={quote(redirect, safe='')}",
                             {"email": email, "create_user": True, "code_challenge": challenge, "code_challenge_method": "s256"})
    assert status == 200, answer
    time.sleep(1.2)
    return secret, html.unescape(subprocess.run(NEWEST % email, shell=True, capture_output=True, text=True).stdout.strip().strip('"'))


def part(address, name):
    return parse_qs(urlsplit(address).query).get(name, [""])[0]


def paste(link, kind=None):
    return call("POST", f"{SERVER}/verify", {"token_hash": part(link, "token"), "type": kind or part(link, "type")})


def exchange(code, secret):
    return call("POST", f"{SERVER}/token?grant_type=pkce", {"auth_code": code, "code_verifier": secret})


def check(what, fine):
    global failed
    print(("passed: " if fine else "FAILED: ") + what)
    failed += not fine


def session(answer, email):
    return answer[0] == 200 and answer[2].get("user", {}).get("email") == email


def refusal(answer, status, code):
    return answer[0] == status and code in (answer[2].get("code"), answer[2].get("error_code"))


ana = f"ana-{secrets.token_hex(4)}@example.com"
for kind in ["signup", "magiclink"]:
    secret, link = ask(ana)
    check(f"a {kind} link names its kind and leads to the app", part(link, "type") == kind and part(link, "redirect_to") == "keepsake://sign-in"
          and part(link, "token").startswith("pkce_") and urlsplit(link).path.endswith("/verify"))
    status, home, _ = call("GET", link)
    code = part(home, "code")
    check("opening it leads back to the app with a code", status == 303 and home.startswith("keepsake://sign-in?code=") and len(code) == 36)
    check("another phone can't use the code", refusal(exchange(code, secrets.token_urlsafe(48)), 400, "bad_code_verifier"))
    check("the phone that asked can", session(exchange(code, secret), ana))
    check("but only once", refusal(exchange(code, secret), 404, "flow_state_not_found"))
    status, home, _ = call("GET", link)
    check("opening it again leads back with an error", status == 303 and part(home, "error_code") == "otp_expired" and part(home, "error") == "access_denied")
    check("and pasting it fails", refusal(paste(link), 403, "otp_expired"))

for kind in [None, "email"]:
    _, link = ask(ana)
    check(f"pasting it unopened signs in{' as any kind' if kind else ''}", session(paste(link, kind), ana))
    check("but only once", refusal(paste(link, kind), 403, "otp_expired"))
ben = f"ben-{secrets.token_hex(4)}@example.com"
_, link = ask(ben)
check("also for a first sign-in", part(link, "type") == "signup" and session(paste(link), ben))

_, older = ask(ana)
secret, newer = ask(ana)
check("a newer email ends the older one", part(call("GET", older)[1], "error_code") == "otp_expired" and refusal(paste(older), 403, "otp_expired"))
check("and works itself", session(exchange(part(call("GET", newer)[1], "code"), secret), ana))
secret, link = ask(ana, "https://elsewhere.example/")
home = call("GET", link)[1]
check("an address the project doesn't allow becomes its site address", home.startswith("http://localhost:3000?code="))
check("whose code works all the same", session(exchange(part(home, "code"), secret), ana))
check("a made-up link fails", refusal(call("POST", f"{SERVER}/verify", {"token_hash": "pkce_" + "0" * 56, "type": "magiclink"}), 403, "otp_expired"))
sys.exit(failed > 0)
