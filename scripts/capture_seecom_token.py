#!/usr/bin/env python3
"""Single-domain local HTTPS capture helper for uapp.seecom.com.cn.

Intercepts ONLY uapp.seecom.com.cn to capture the user's own Seecom Authorization
token + refreshToken (via a 1-shot 10003 refresh trigger) and writes them directly
to ~/.config/homepulse/local_secrets.json (0600). All other HTTPS domains are
tunneled raw and untouched to the existing upstream proxy (127.0.0.1:7897).
"""

from __future__ import annotations

import gzip
import json
import os
import select
import socket
import ssl
import subprocess
import sys
import tempfile
import threading
import time
import urllib.request
from pathlib import Path
from typing import Any

TARGET_HOST = "uapp.seecom.com.cn"
TARGET_HOSTS = {"uapp.seecom.com.cn", "uapi.seecom.com.cn"}
LISTEN_HOST = "127.0.0.1"
LISTEN_PORT = 8899
UPSTREAM_PROXY_HOST = "127.0.0.1"
UPSTREAM_PROXY_PORT = 7897

CONFIG_DIR = Path.home() / ".config" / "homepulse"
SECRETS_PATH = CONFIG_DIR / "local_secrets.json"
CA_DIR = CONFIG_DIR / "capture_certs"
CA_KEY = CA_DIR / "homepulse_capture_ca.key"
CA_CERT = CA_DIR / "homepulse_capture_ca.crt"
LEAF_KEY = CA_DIR / "uapp_seecom.key"
LEAF_CERT = CA_DIR / "uapp_seecom.crt"


def ensure_certs() -> None:
    CA_DIR.mkdir(parents=True, exist_ok=True)
    if not (CA_KEY.exists() and CA_CERT.exists()):
        subprocess.run(
            [
                "openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes",
                "-keyout", str(CA_KEY),
                "-out", str(CA_CERT),
                "-days", "7",
                "-subj", "/CN=HomePulse Local Capture CA/O=HomePulse",
            ],
            check=True,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )
        os.chmod(CA_KEY, 0o600)

    if not (LEAF_KEY.exists() and LEAF_CERT.exists()):
        csr = CA_DIR / "uapp_seecom.csr"
        ext = CA_DIR / "uapp_seecom.ext"
        ext.write_text(
            "basicConstraints=CA:FALSE\n"
            "keyUsage=digitalSignature,keyEncipherment\n"
            "extendedKeyUsage=serverAuth\n"
            "subjectAltName=DNS:uapp.seecom.com.cn,DNS:uapi.seecom.com.cn\n",
            encoding="utf-8",
        )
        subprocess.run(
            [
                "openssl", "req", "-newkey", "rsa:2048", "-nodes",
                "-keyout", str(LEAF_KEY),
                "-out", str(csr),
                "-subj", f"/CN={TARGET_HOST}",
            ],
            check=True,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )
        subprocess.run(
            [
                "openssl", "x509", "-req",
                "-in", str(csr),
                "-CA", str(CA_CERT),
                "-CAkey", str(CA_KEY),
                "-CAcreateserial",
                "-out", str(LEAF_CERT),
                "-days", "7",
                "-sha256",
                "-extfile", str(ext),
            ],
            check=True,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )
        os.chmod(LEAF_KEY, 0o600)


class CaptureState:
    def __init__(self) -> None:
        self.lock = threading.Lock()
        self.token: str = ""
        self.refresh_token: str = ""
        self.shortcode: str = ""
        self.triggered_refresh_once: bool = False
        self.first_token_at: float = 0.0
        self.done_event = threading.Event()

    def record(self, token: str = "", refresh_token: str = "", shortcode: str = "") -> None:
        with self.lock:
            changed = False
            if token and token != self.token:
                self.token = token
                if not self.first_token_at:
                    self.first_token_at = time.time()
                changed = True
            if refresh_token and refresh_token != self.refresh_token:
                self.refresh_token = refresh_token
                changed = True
            if shortcode and shortcode != self.shortcode:
                self.shortcode = shortcode
                changed = True
            if changed:
                self._persist_locked()
            if self.token and self.refresh_token:
                self.done_event.set()

    def _persist_locked(self) -> None:
        data: dict[str, Any] = {}
        if SECRETS_PATH.exists():
            try:
                data = json.loads(SECRETS_PATH.read_text(encoding="utf-8"))
            except Exception:
                data = {}
        seecom = data.setdefault("seecom", {})
        if self.token:
            seecom["token"] = self.token
        if self.refresh_token:
            seecom["refresh_token"] = self.refresh_token
        if self.shortcode:
            seecom["shortcode"] = self.shortcode
        SECRETS_PATH.parent.mkdir(parents=True, exist_ok=True)
        tmp = SECRETS_PATH.with_suffix(".tmp")
        tmp.write_text(json.dumps(data, ensure_ascii=False, indent=2), encoding="utf-8")
        os.chmod(tmp, 0o600)
        tmp.replace(SECRETS_PATH)
        print(
            f"[CAPTURE] saved token(len={len(self.token)}) refresh_token(len={len(self.refresh_token)}) shortcode={self.shortcode or '(unchanged)'}",
            flush=True,
        )


def _read_http_message(sock: socket.socket) -> tuple[str, dict[str, str], bytes] | None:
    buf = b""
    while b"\r\n\r\n" not in buf:
        chunk = sock.recv(8192)
        if not chunk:
            return None
        buf += chunk
        if len(buf) > 262144:
            return None
    head, rest = buf.split(b"\r\n\r\n", 1)
    lines = head.decode("iso-8859-1", errors="ignore").split("\r\n")
    if not lines:
        return None
    req_line = lines[0]
    headers: dict[str, str] = {}
    for ln in lines[1:]:
        if ":" in ln:
            k, v = ln.split(":", 1)
            headers[k.strip()] = v.strip()

    cl_str = None
    for k, v in headers.items():
        if k.lower() == "content-length":
            cl_str = v
            break
    body = rest
    if cl_str is not None:
        need = int(cl_str)
        while len(body) < need:
            chunk = sock.recv(min(16384, need - len(body)))
            if not chunk:
                break
            body += chunk
        body = body[:need]
    return req_line, headers, body


def _tunnel_raw(client: socket.socket, host: str, port: int) -> None:
    """Pass non-target hosts transparently via existing upstream proxy (127.0.0.1:7897) or direct."""
    upstream = None
    try:
        try:
            upstream = socket.create_connection((UPSTREAM_PROXY_HOST, UPSTREAM_PROXY_PORT), timeout=5)
            upstream.sendall(f"CONNECT {host}:{port} HTTP/1.1\r\nHost: {host}:{port}\r\n\r\n".encode())
            resp = b""
            while b"\r\n\r\n" not in resp:
                c = upstream.recv(4096)
                if not c:
                    break
                resp += c
            if b" 200 " not in resp.split(b"\r\n", 1)[0]:
                upstream.close()
                upstream = None
        except Exception:
            if upstream:
                upstream.close()
            upstream = None

        if upstream is None:
            upstream = socket.create_connection((host, port), timeout=5)

        client.sendall(b"HTTP/1.1 200 Connection Established\r\n\r\n")
        sockets = [client, upstream]
        while True:
            r, _, _ = select.select(sockets, [], [], 30)
            if not r:
                break
            for s in r:
                data = s.recv(32768)
                if not data:
                    return
                other = upstream if s is client else client
                other.sendall(data)
    except Exception:
        pass
    finally:
        if upstream:
            try:
                upstream.close()
            except Exception:
                pass


def _forward_to_seecom(host: str, method: str, path: str, headers: dict[str, str], body: bytes) -> tuple[int, dict[str, str], bytes]:
    url = f"https://{host}{path}"
    fwd_headers = {}
    for k, v in headers.items():
        kl = k.lower()
        if kl in ("host", "proxy-connection", "connection", "content-length", "accept-encoding"):
            continue
        fwd_headers[k] = v
    fwd_headers["Accept-Encoding"] = "identity"

    opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))
    req = urllib.request.Request(url, data=body if method in ("POST", "PUT", "PATCH") else None, headers=fwd_headers, method=method)
    try:
        with opener.open(req, timeout=15) as resp:
            raw = resp.read()
            resp_headers = dict(resp.headers.items())
            if resp_headers.get("Content-Encoding", "").lower() == "gzip":
                raw = gzip.decompress(raw)
            return resp.status, resp_headers, raw
    except urllib.error.HTTPError as err:
        raw = err.read()
        return err.code, dict(err.headers.items()), raw


def _handle_mitm_seecom(client: socket.socket, host: str, ssl_ctx: ssl.SSLContext, state: CaptureState) -> None:
    client.sendall(b"HTTP/1.1 200 Connection Established\r\n\r\n")
    tls_conn = None
    try:
        tls_conn = ssl_ctx.wrap_socket(client, server_side=True)
        tls_conn.settimeout(25)
        while True:
            msg = _read_http_message(tls_conn)
            if not msg:
                break
            req_line, headers, body = msg
            parts = req_line.split(" ")
            if len(parts) < 2:
                break
            method, path = parts[0], parts[1]

            auth = ""
            for k, v in headers.items():
                if k.lower() == "authorization":
                    auth = v.strip()
                    break

            req_sc = ""
            if body:
                try:
                    j = json.loads(body.decode("utf-8", errors="ignore"))
                    if isinstance(j, dict):
                        req_sc = str(j.get("shortcode") or j.get("shortCode") or "")
                except Exception:
                    pass

            print(f"[SEECOM] {method} {host}{path} auth={'YES' if auth else 'NO'}", flush=True)

            # Case 1: /auth/refreshToken -> capture old refreshToken AND new token+refreshToken from real server
            if "/auth/refreshToken" in path:
                if auth:
                    state.record(refresh_token=auth)
                status, rh, rbody = _forward_to_seecom(host, method, path, headers, body)
                try:
                    rj = json.loads(rbody.decode("utf-8", errors="ignore"))
                    d = rj.get("data") if isinstance(rj, dict) else None
                    if isinstance(d, dict):
                        state.record(
                            token=str(d.get("token") or ""),
                            refresh_token=str(d.get("refreshToken") or ""),
                        )
                except Exception:
                    pass
                _send_http_response(tls_conn, status, rh, rbody)
                continue

            # Case 2: /auth/wechatMediaAuth -> capture fresh token + refreshToken directly
            if "/auth/wechatMediaAuth" in path:
                status, rh, rbody = _forward_to_seecom(host, method, path, headers, body)
                try:
                    rj = json.loads(rbody.decode("utf-8", errors="ignore"))
                    d = rj.get("data") if isinstance(rj, dict) else None
                    if isinstance(d, dict):
                        state.record(
                            token=str(d.get("token") or ""),
                            refresh_token=str(d.get("refreshToken") or ""),
                        )
                except Exception:
                    pass
                _send_http_response(tls_conn, status, rh, rbody)
                continue

            # Case 3: Any authenticated ufi-mobile API call
            if auth and "/wechat/interface/ufi-mobile/" in path:
                state.record(token=auth, shortcode=req_sc)
                trigger_10003 = False
                with state.lock:
                    if not state.refresh_token and not state.triggered_refresh_once and any(
                        p in path for p in ("/device/info", "/package/myPackages", "/user/info", "/device/lastFlushFlows")
                    ):
                        state.triggered_refresh_once = True
                        trigger_10003 = True

                if trigger_10003:
                    # One-shot synthetic 10003 makes Seecom H5 automatically call /auth/refreshToken
                    # with its stored refreshToken and immediately retry the original call seamlessly!
                    print("[SEECOM] triggering 1-shot 10003 so client calls /auth/refreshToken...", flush=True)
                    fake = json.dumps({"code": "10003", "msg": "token expired"}).encode("utf-8")
                    _send_http_response(tls_conn, 200, {"Content-Type": "application/json;charset=UTF-8"}, fake)
                    continue

            status, rh, rbody = _forward_to_seecom(host, method, path, headers, body)
            _send_http_response(tls_conn, status, rh, rbody)
    except Exception as exc:
        print(f"[MITM ERR] {exc}", flush=True)
    finally:
        if tls_conn:
            try:
                tls_conn.close()
            except Exception:
                pass


def _send_http_response(conn: socket.socket, status: int, headers: dict[str, str], body: bytes) -> None:
    out_lines = [f"HTTP/1.1 {status} OK"]
    for k, v in headers.items():
        if k.lower() in ("transfer-encoding", "content-length", "connection", "content-encoding"):
            continue
        out_lines.append(f"{k}: {v}")
    out_lines.append(f"Content-Length: {len(body)}")
    out_lines.append("Connection: keep-alive")
    payload = ("\r\n".join(out_lines) + "\r\n\r\n").encode("iso-8859-1", errors="ignore") + body
    conn.sendall(payload)


def _handle_client(client: socket.socket, ssl_ctx: ssl.SSLContext, state: CaptureState) -> None:
    try:
        client.settimeout(15)
        msg = _read_http_message(client)
        if not msg:
            return
        req_line, headers, body = msg
        parts = req_line.split(" ")
        if len(parts) < 2:
            return
        method, target = parts[0], parts[1]
        if method.upper() == "CONNECT":
            host, _, port_s = target.partition(":")
            port = int(port_s or "443")
            if host in TARGET_HOSTS:
                print(f"[CONNECT-MITM] {host}:{port}", flush=True)
                _handle_mitm_seecom(client, host, ssl_ctx, state)
            else:
                if "seecom" in host or "weixin" in host:
                    print(f"[CONNECT-TUNNEL] {host}:{port}", flush=True)
                _tunnel_raw(client, host, port)
        else:
            # Plain HTTP proxy request -> forward to upstream proxy
            try:
                up = socket.create_connection((UPSTREAM_PROXY_HOST, UPSTREAM_PROXY_PORT), timeout=5)
                raw_req = (req_line + "\r\n" + "\r\n".join(f"{k}: {v}" for k, v in headers.items()) + "\r\n\r\n").encode("iso-8859-1") + body
                up.sendall(raw_req)
                while True:
                    d = up.recv(32768)
                    if not d:
                        break
                    client.sendall(d)
                up.close()
            except Exception:
                pass
    except Exception:
        pass
    finally:
        try:
            client.close()
        except Exception:
            pass


def main() -> int:
    ensure_certs()
    if "--init-cert-only" in sys.argv:
        print(f"CA_CERT={CA_CERT}")
        return 0

    ssl_ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    ssl_ctx.load_cert_chain(certfile=str(LEAF_CERT), keyfile=str(LEAF_KEY))
    ssl_ctx.set_alpn_protocols(["http/1.1"])

    state = CaptureState()
    srv = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    srv.bind((LISTEN_HOST, LISTEN_PORT))
    srv.listen(64)
    srv.settimeout(1.0)
    print(f"[CAPTURE] listening on {LISTEN_HOST}:{LISTEN_PORT} (MITM ONLY {TARGET_HOST})", flush=True)

    max_wait = int(os.environ.get("CAPTURE_TIMEOUT_SEC", "90"))
    t_start = time.time()
    try:
        while (time.time() - t_start) < max_wait:
            if state.done_event.is_set():
                time.sleep(1.0)  # let final response flush cleanly to WeChat
                break
            if state.token and state.first_token_at and (time.time() - state.first_token_at) > 5.0:
                # Got valid token even if client didn't emit refreshToken within 5s
                break
            try:
                client, _ = srv.accept()
            except socket.timeout:
                continue
            threading.Thread(target=_handle_client, args=(client, ssl_ctx, state), daemon=True).start()
    finally:
        srv.close()

    if state.token:
        print(f"[CAPTURE] SUCCESS token={bool(state.token)} refresh_token={bool(state.refresh_token)}", flush=True)
        return 0
    print("[CAPTURE] TIMEOUT without capturing token", flush=True)
    return 1


if __name__ == "__main__":
    raise SystemExit(main())
