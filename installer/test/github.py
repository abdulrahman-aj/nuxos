"""github.py REPOSITORY: stand in for GitHub on 127.0.0.1:8443, with the local bare REPOSITORY as
the one that flake.nix names. Answers what Nix asks for a `github:` flake: which commit a branch is
at, and that commit's files. The VM tests lead a guest's github.com here (vm.py, guest/github.sh).
Its certificate, github.pem, is in the current directory."""
import http.server
import json
import os
import re
import ssl
import subprocess
import sys

with open(f"{os.path.dirname(os.path.abspath(__file__))}/../flake.lock") as f:
    NUXOS = json.load(f)["nodes"]["nuxos"]["original"]
SLUG = re.escape(f"{NUXOS['owner']}/{NUXOS['repo']}")


def git(*args):
    return subprocess.run(["git", "-C", sys.argv[1], *args], stdout=subprocess.PIPE, check=True).stdout


class Handler(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        try:
            if m := re.fullmatch(rf"/repos/{SLUG}/commits/(\w+)", self.path):
                commit, tree = git("log", "-1", "--format=%H %T", m[1], "--").decode().split()
                body = json.dumps({"sha": commit, "commit": {"tree": {"sha": tree}}}).encode()
            elif m := re.fullmatch(rf"/{SLUG}/archive/(\w+)\.tar\.gz", self.path):
                body = git("archive", "--format=tar.gz", "--prefix=nuxos/", m[1])
            else:
                return self.send_error(404)
        except subprocess.CalledProcessError:
            return self.send_error(404)
        self.send_response(200)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)


server = http.server.ThreadingHTTPServer(("127.0.0.1", 8443), Handler)
tls = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
tls.load_cert_chain("github.pem", "github.key")
# The handshake is left to each request's own thread, so a client that sends nothing blocks no other.
server.socket = tls.wrap_socket(server.socket, server_side=True, do_handshake_on_connect=False)
server.serve_forever()
