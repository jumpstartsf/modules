#!/usr/bin/env python3
"""A machine outside AWS gets a GitHub token from the GitHub access app.

It signs in to AWS with a certificate (IAM Roles Anywhere), so there is no AWS key and
no GitHub key on it. The private key is made here and never leaves the machine.

  python3 machine.py new <folder> <name>          makes the key, and prints the certificate to
                                                  list in the module's functions.*.machines.
                                                  For a new key, delete the folder first
  python3 machine.py token <folder> <settings>    prints a token. settings is the machine's line
                                                  in the module's machines output

Standard library only, plus the openssl command.

A copy of clients/machine.py in github.com/jumpstartsf/github-access-app, which has its
tests. Change it there first.
"""

import base64
import hashlib
import hmac
import json
import os
import secrets
import ssl
import subprocess
import sys
import tempfile
import urllib.error
import urllib.request
from datetime import datetime, timezone

KEY, CERTIFICATE, AUTHORITY = "machine.key", "machine.crt", "authority.crt"
DAYS = "3650"
CONFIG = """[req]
distinguished_name = name
[name]
[ca]
basicConstraints = critical, CA:true, pathlen:0
keyUsage = critical, keyCertSign
subjectKeyIdentifier = hash
[machine]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = clientAuth
"""


def openssl(*args, data=None):
    done = subprocess.run(["openssl", *args], input=data, capture_output=True)
    if done.returncode:
        raise OSError(f"openssl {args[0]} failed: {done.stderr.decode(errors='replace').strip()[-300:]}")
    return done.stdout


def der(certificate):
    """A certificate on one line."""
    with open(certificate) as f:
        return base64.b64encode(ssl.PEM_cert_to_DER_cert(f.read())).decode()


def new(folder, name):
    """Makes this machine's key and certificate in folder, and returns the certificate that AWS is to trust.

    AWS trusts an authority, not a certificate. So this makes an authority for this one
    machine, signs once with it, and throws its key away. Asked again, it gives the same."""
    if not name or not all(c.isascii() and (c.isalnum() or c == "-") for c in name):
        raise ValueError("a machine's name has only letters, digits and dashes")
    if os.path.exists(os.path.join(folder, KEY)):
        return der(os.path.join(folder, AUTHORITY))
    os.makedirs(folder, mode=0o700, exist_ok=True)
    with tempfile.TemporaryDirectory() as tmp:
        at = lambda file: os.path.join(tmp, file)
        with open(at("conf"), "w") as f:
            f.write(CONFIG)
        for key in ("ca.key", KEY):
            openssl("ecparam", "-name", "prime256v1", "-genkey", "-noout", "-out", at(key))
        openssl("req", "-x509", "-new", "-key", at("ca.key"), "-sha256", "-days", DAYS, "-subj", f"/CN={name} authority",
                "-config", at("conf"), "-extensions", "ca", "-out", at("ca.crt"))
        openssl("req", "-new", "-key", at(KEY), "-sha256", "-subj", f"/CN={name}", "-config", at("conf"), "-out", at("csr"))
        openssl("x509", "-req", "-in", at("csr"), "-CA", at("ca.crt"), "-CAkey", at("ca.key"), "-set_serial", str(secrets.randbits(120) + 1),
                "-days", DAYS, "-sha256", "-extfile", at("conf"), "-extensions", "machine", "-out", at(CERTIFICATE))
        os.rename(at("ca.crt"), at(AUTHORITY))
        for file in (AUTHORITY, CERTIFICATE, KEY):   # the key last: once it is there, all of it is
            with open(at(file), "rb") as made:
                out = os.open(os.path.join(folder, file), os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
                with os.fdopen(out, "wb") as f:
                    f.write(made.read())
    return der(os.path.join(folder, AUTHORITY))


def signed_headers(algorithm, credential, sign, service, region, url, body, extra, now):
    """AWS's Signature Version 4, for a POST. sign gives the hex signature of the text."""
    _, _, host, path = url.split("/", 3)
    path, _, query = path.partition("?")
    stamp = now.strftime("%Y%m%dT%H%M%SZ")
    headers = {"content-type": "application/json", "host": host, "x-amz-date": stamp, **extra}
    names = ";".join(sorted(headers))
    canonical = "\n".join(["POST", "/" + path, query, *(f"{k}:{headers[k]}" for k in sorted(headers)), "", names, hashlib.sha256(body).hexdigest()])
    scope = f"{stamp[:8]}/{region}/{service}/aws4_request"
    text = "\n".join([algorithm, stamp, scope, hashlib.sha256(canonical.encode()).hexdigest()])
    del headers["host"]   # urllib sends its own, the same
    return {**headers, "authorization": f"{algorithm} Credential={credential}/{scope}, SignedHeaders={names}, Signature={sign(text, stamp[:8])}"}


def post(url, body, headers, opener=urllib.request.urlopen):
    request = urllib.request.Request(url, data=body, method="POST", headers=headers)
    try:
        with opener(request, timeout=70) as r:
            return r.headers, json.loads(r.read() or b"null")
    except urllib.error.HTTPError as e:
        # Says which part of the setup AWS doesn't accept. It never holds a secret.
        raise OSError(f"AWS answered {e.code}: {e.read(500).decode(errors='replace')}") from None


class Machine:
    """settings: region, trust anchor, profile, role and function, with a comma between them."""

    def __init__(self, folder, settings, opener=urllib.request.urlopen):
        try:
            self.region, self.anchor, self.profile, self.role, self.function = settings.split(",")
        except ValueError:
            raise ValueError("the machine's settings are five values with a comma between them") from None
        self.folder, self.opener = folder, opener

    def _session(self, now):
        key, certificate = (os.path.join(self.folder, f) for f in (KEY, CERTIFICATE))
        if not os.path.exists(key):
            raise FileNotFoundError(f"there is no {KEY} in {self.folder}: make it with new")
        serial = int(openssl("x509", "-in", certificate, "-noout", "-serial").decode().strip().partition("=")[2], 16)
        url = f"https://rolesanywhere.{self.region}.amazonaws.com/sessions"
        body = json.dumps({"durationSeconds": 900, "profileArn": self.profile, "roleArn": self.role, "trustAnchorArn": self.anchor}).encode()
        sign = lambda text, _: openssl("dgst", "-sha256", "-sign", key, data=text.encode()).hex()
        headers = signed_headers("AWS4-X509-ECDSA-SHA256", serial, sign, "rolesanywhere", self.region, url, body, {"x-amz-x509": der(certificate)}, now)
        return post(url, body, headers, self.opener)[1]["credentialSet"][0]["credentials"]

    def token(self, now=None):
        """The function's answer: token, expires_at and permissions."""
        now = now or datetime.now(timezone.utc)
        c = self._session(now)

        def sign(text, day):
            key = ("AWS4" + c["secretAccessKey"]).encode()
            for part in (day, self.region, "lambda", "aws4_request"):
                key = hmac.new(key, part.encode(), hashlib.sha256).digest()
            return hmac.new(key, text.encode(), hashlib.sha256).hexdigest()

        url = f"https://lambda.{self.region}.amazonaws.com/2015-03-31/functions/{self.function}/invocations?Qualifier=live"
        headers = signed_headers("AWS4-HMAC-SHA256", c["accessKeyId"], sign, "lambda", self.region, url, b"{}", {"x-amz-security-token": c["sessionToken"]}, now)
        answered, out = post(url, b"{}", headers, self.opener)
        if answered.get("X-Amz-Function-Error") or not isinstance(out, dict) or not out.get("token"):
            why = (out.get("errorMessage") or out.get("refused")) if isinstance(out, dict) else None
            raise OSError(f"the GitHub access app gave no token: {why or 'it gave no reason'}")
        return out


def main(args):
    if len(args) == 3 and args[0] == "new":
        print(new(args[1], args[2]))
    elif len(args) == 3 and args[0] == "token":
        print(Machine(args[1], args[2]).token()["token"])
    else:
        sys.exit(__doc__)


if __name__ == "__main__":
    try:
        main(sys.argv[1:])
    except (OSError, ValueError) as e:
        sys.exit(f"machine.py: {e}")
