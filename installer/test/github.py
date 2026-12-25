"""github.py REPOSITORY: stand in for GitHub on 127.0.0.1:8443, with the local bare REPOSITORY as
the one that flake.nix names, for Git to fetch from. Anything else, such as GitHub's API, isn't
found. The VM tests lead a guest's github.com here (vm.py, guest/github.sh). Its certificate,
github.pem, is in the current directory."""
import http.server
import json
import os
import ssl
import subprocess
import sys
import urllib.parse

with open(f"{os.path.dirname(os.path.abspath(__file__))}/../flake.lock") as f:
    PATH = urllib.parse.urlsplit(json.load(f)["nodes"]["nuxos"]["original"]["url"]).path


class Handler(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        path, _, query = self.path.partition("?")
        if not path.startswith(f"{PATH}/"):
            return self.send_error(404)
        # Git's own server for HTTP, which is a CGI program.
        body = self.rfile.read(int(self.headers.get("Content-Length", 0)))
        env = {"GIT_PROJECT_ROOT": os.path.abspath(sys.argv[1]), "PATH_INFO": path.removeprefix(PATH), "GIT_HTTP_EXPORT_ALL": "1",
               "REQUEST_METHOD": self.command, "QUERY_STRING": query, "CONTENT_TYPE": self.headers.get("Content-Type", ""),
               "HTTP_CONTENT_ENCODING": self.headers.get("Content-Encoding", ""), "HTTP_GIT_PROTOCOL": self.headers.get("Git-Protocol", "")}
        head, _, body = subprocess.run(["git", "http-backend"], input=body, env=os.environ | env, stdout=subprocess.PIPE).stdout.partition(b"\r\n\r\n")
        self.log_request(200)
        self.wfile.write(b"HTTP/1.0 200 OK\r\n%s\r\nContent-Length: %d\r\n\r\n%s" % (head, len(body), body))

    do_POST = do_GET


server = http.server.ThreadingHTTPServer(("127.0.0.1", 8443), Handler)
tls = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
tls.load_cert_chain("github.pem", "github.key")
# The handshake is left to each request's own thread, so a client that sends nothing blocks no other.
server.socket = tls.wrap_socket(server.socket, server_side=True, do_handshake_on_connect=False)
server.serve_forever()
