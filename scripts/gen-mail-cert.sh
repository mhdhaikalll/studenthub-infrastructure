#!/bin/sh
# Self-signed certificate for the Mailpit test relay, so the backend's SMTP client
# can STARTTLS to it exactly as it would to a real relay. The backend trusts it
# via NODE_EXTRA_CA_CERTS. Test-only; never reuse this certificate elsewhere.
set -eu
cd "$(dirname "$0")/../mailpit/certs"
if [ -f mailpit.crt ]; then echo "mailpit/certs/mailpit.crt exists; delete to regenerate." >&2; exit 1; fi
MSYS_NO_PATHCONV=1 openssl req -x509 -newkey rsa:2048 -nodes -days 825 \
  -keyout mailpit.key -out mailpit.crt \
  -subj "/CN=mailpit" -addext "subjectAltName=DNS:mailpit"
chmod 644 mailpit.crt mailpit.key   # read by the mailpit container user
echo "wrote mailpit/certs/mailpit.{crt,key}"
