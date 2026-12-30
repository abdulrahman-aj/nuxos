# Run as root in the installed system. Until it shuts down, github.com is test/github.py on the
# build host, and so is its API, which nothing here should need and which isn't found. Only mounts
# over two files change, so the installed disk stays as it was.
set -e
hosts=$(readlink -f /etc/hosts) certificates=$(readlink -f /etc/ssl/certs/ca-certificates.crt)
until curl -fsS http://10.0.2.2:8419/github.pem -o /run/github.pem; do sleep 1; done
{ cat "$hosts"; echo "10.0.2.100 github.com api.github.com"; } >/run/hosts
cat "$certificates" /run/github.pem >/run/certificates
mount --bind /run/hosts "$hosts"
mount --bind /run/certificates "$certificates"
