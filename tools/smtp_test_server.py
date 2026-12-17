#!/usr/bin/env python3
"""Minimal implicit-TLS SMTP test server (AUTH LOGIN, one message saved).

Usage: smtp_test_server.py PORT CERT KEY OUT_MAIL
"""
import base64
import socket
import ssl
import sys

port = int(sys.argv[1])
cert = sys.argv[2]
key = sys.argv[3]
out_mail = sys.argv[4]

ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
ctx.load_cert_chain(cert, key)

listener = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
listener.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
listener.bind(("127.0.0.1", port))
listener.listen(8)


def reply(conn, line):
    conn.sendall((line + "\r\n").encode())


def read_line(conn, buf):
    while b"\n" not in buf:
        chunk = conn.recv(4096)
        if not chunk:
            return None, buf
        buf += chunk
    line, buf = buf.split(b"\n", 1)
    return line.rstrip(b"\r").decode("utf-8", "replace"), buf


while True:
    try:
        raw, _ = listener.accept()
    except OSError:
        break
    try:
        conn = ctx.wrap_socket(raw, server_side=True)
    except Exception:
        raw.close()
        continue
    buf = b""
    data_mode = False
    message = []
    try:
        reply(conn, "220 smtp.test ESMTP ready")
        while True:
            line, buf = read_line(conn, buf)
            if line is None:
                break
            if data_mode:
                if line == ".":
                    data_mode = False
                    with open(out_mail, "a", encoding="utf-8") as fh:
                        fh.write("\n".join(message) + "\n---END-MESSAGE---\n")
                    reply(conn, "250 OK queued")
                else:
                    message.append(line)
                continue
            upper = line.upper()
            if upper.startswith("EHLO") or upper.startswith("HELO"):
                reply(conn, "250-smtp.test")
                reply(conn, "250 AUTH LOGIN")
            elif upper == "AUTH LOGIN":
                reply(conn, "334 VXNlcm5hbWU6")
                user_line, buf = read_line(conn, buf)
                if user_line is None:
                    break
                reply(conn, "334 UGFzc3dvcmQ6")
                pass_line, buf = read_line(conn, buf)
                if pass_line is None:
                    break
                reply(conn, "235 2.7.0 Authentication successful")
            elif upper.startswith("MAIL FROM"):
                reply(conn, "250 OK")
            elif upper.startswith("RCPT TO"):
                reply(conn, "250 OK")
            elif upper == "DATA":
                reply(conn, "354 End data with <CR><LF>.<CR><LF>")
                data_mode = True
            elif upper == "QUIT":
                reply(conn, "221 Bye")
                break
            else:
                reply(conn, "250 OK")
    finally:
        try:
            conn.close()
        except Exception:
            pass
