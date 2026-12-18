#!/usr/bin/env python3
"""
8.8 Robustheitstest: schickt gezielt kaputte/falsche Pakete an Server und Client und prueft,
ob das Verhalten zur FSM passt.

Aufruf: python3 robust.py <projektordner> <arbeitsordner> [serverport]
(wird von run_all.sh aufgerufen: ./run_all.sh robust)

Teil A: dieses Skript spielt einen (boesartigen) Client gegen deinen echten Server.
Teil B: dieses Skript spielt einen (boesartigen) Server gegen deinen echten Client.
"""
import os
import random
import socket
import struct
import subprocess
import sys
import time

# ------------------------------------------------------------------ CRC-32C (Castagnoli)
_POLY = 0x82F63B78  # gespiegeltes 0x1EDC6F41
_TABLE = []
for i in range(256):
    c = i
    for _ in range(8):
        c = (c >> 1) ^ _POLY if c & 1 else c >> 1
    _TABLE.append(c)


def crc32c(data: bytes) -> int:
    c = 0xFFFFFFFF
    for b in data:
        c = _TABLE[(c ^ b) & 0xFF] ^ (c >> 8)
    return c ^ 0xFFFFFFFF


assert crc32c(b"123456789") == 0xE3069283, "CRC32C-Selbsttest fehlgeschlagen"


# ------------------------------------------------------------------ Pakete bauen
def start_packet(session, name, length, nr=0, ident=b"Start", bad_crc=False):
    body = ident + struct.pack(">QH", length, len(name.encode())) + name.encode()
    crc = crc32c(body) ^ (0xDEADBEEF if bad_crc else 0)
    return struct.pack(">HB", session, nr) + body + struct.pack(">I", crc)


def data_packet(session, nr, payload):
    return struct.pack(">HB", session, nr) + payload


def ack_packet(session, nr, window=1, crc=None):
    p = struct.pack(">HBB", session, nr & 0xFF, window)
    return p + (struct.pack(">I", crc) if crc is not None else b"")


def parse_ack(p):
    if len(p) < 4:
        return None
    s, nr, win = struct.unpack(">HBB", p[:4])
    crc = struct.unpack(">I", p[4:8])[0] if len(p) >= 8 else None
    return s, nr, win, crc


results = []


def check(name, expected, ok, detail=""):
    results.append(ok)
    status = "OK        " if ok else "ABWEICHUNG"
    print(f"[{status}] {name}")
    print(f"             erwartet: {expected}")
    if detail:
        print(f"             beobachtet: {detail}")


# ------------------------------------------------------------------ Teil A: Server
def test_server(root, work, port):
    print("=" * 78)
    print("Teil A: Tests gegen den Server (Skript spielt einen fehlerhaften Client)")
    print("=" * 78)
    srvdir = os.path.join(work, "srv_robust")
    os.makedirs(srvdir, exist_ok=True)
    log = open(os.path.join(work, "server_robust.log"), "w")
    server = subprocess.Popen([os.path.join(root, "filetransfer"), "server", str(port)],
                              cwd=srvdir, stdout=log, stderr=subprocess.STDOUT)
    time.sleep(1.5)
    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    srv = ("127.0.0.1", port)

    def send_recv(pkt, wait=1.0):
        sock.sendto(pkt, srv)
        sock.settimeout(wait)
        acks = []
        try:
            while True:
                data, _ = sock.recvfrom(2048)
                acks.append(parse_ack(data))
                sock.settimeout(0.3)
        except socket.timeout:
            pass
        return acks

    try:
        sess = random.randint(1, 65535)
        content = b"Robustheitstest-0123456789"

        a = send_recv(start_packet(sess, "robust.txt", len(content), bad_crc=True))
        check("A1 Startpaket mit falscher CRC", "kein ACK (Paket wird verworfen)", a == [], f"{len(a)} ACK(s)")

        a = send_recv(start_packet(sess, "robust.txt", len(content), ident=b"Stxrt"))
        check("A2 Startpaket mit falscher Kennung 'Stxrt'", "kein ACK", a == [], f"{len(a)} ACK(s)")

        a = send_recv(start_packet(sess, "robust.txt", len(content), nr=1))
        check("A3 Startpaket mit Paketnummer 1 statt 0", "kein ACK", a == [], f"{len(a)} ACK(s)")

        a = send_recv(b"\x12")
        check("A4 Paket mit nur 1 Byte (Header unvollstaendig)", "kein ACK, Server laeuft weiter",
              a == [] and server.poll() is None, f"{len(a)} ACK(s), Server laeuft: {server.poll() is None}")

        a = send_recv(start_packet(sess, "../boese.txt", len(content)))
        check("A5 Startpaket mit unerlaubtem Dateinamen '../boese.txt' (CRC korrekt)",
              "kein ACK bzw. keine Datei ausserhalb des Zielordners",
              a == [] and not os.path.exists(os.path.join(work, "boese.txt")),
              f"{len(a)} ACK(s); Hinweis: ein ACK hier heisst, die SW-Schicht bestaetigt vor der Namenspruefung")

        sess = random.randint(1, 65535)
        a = send_recv(start_packet(sess, "robust.txt", len(content)))
        ok = len(a) == 1 and a[0][0] == sess and a[0][1] == 0
        check("A6 gueltiges Startpaket", f"genau ein ACK 0 mit Session {sess}", ok, f"{a}")

        a = send_recv(start_packet(sess, "robust.txt", len(content)))
        ok = len(a) == 1 and a[0][1] == 0
        check("A7 Startpaket wiederholt (ACK ging 'verloren')", "ACK 0 wird erneut gesendet", ok, f"{a}")

        a = send_recv(data_packet((sess + 1) % 65536, 1, content[:10]))
        check("A8 Datenpaket mit fremder Session-ID", "kein ACK (fremde Session ignoriert)", a == [], f"{a}")

        a = send_recv(data_packet(sess, 5, content[:10]))
        check("A9 Datenpaket mit falscher Sequenznummer 5 (erwartet 1)", "kein ACK", a == [], f"{a}")

        a = send_recv(data_packet(sess, 1, content[:10]))
        ok = len(a) == 1 and a[0][1] == 1
        check("A10 korrektes Datenpaket Nr. 1", "ACK 1", ok, f"{a}")

        a = send_recv(data_packet(sess, 1, content[:10]))
        ok = len(a) == 1 and a[0][1] == 1
        check("A11 Datenpaket Nr. 1 doppelt (Duplikat)", "ACK 1 erneut, Daten nicht doppelt geschrieben", ok, f"{a}")

        a = send_recv(data_packet(sess, 0, content[:10]))
        check("A12 altes Paket Nr. 0 (veraltete Sequenznummer)", "kein ACK", a == [], f"{a}")

        a = send_recv(data_packet(sess, 2, content[10:]))
        ok = len(a) == 1 and a[0][1] == 2
        check("A13 restliche Daten Nr. 2", "ACK 2", ok, f"{a}")

        crc = crc32c(content)
        a = send_recv(data_packet(sess, 3, struct.pack(">I", crc)))
        ok = len(a) == 1 and a[0][1] == 3 and a[0][3] == crc
        check("A14 CRC-Paket Nr. 3", f"ACK 3 mit Server-CRC = {crc:08x}", ok,
              f"{a}" + (f" (Server-CRC {a[0][3]:08x})" if a and a[0][3] is not None else ""))

        a = send_recv(data_packet(sess, 3, struct.pack(">I", crc)))
        ok = len(a) == 1 and a[0][1] == 3 and a[0][3] == crc
        check("A15 CRC-Paket wiederholt (letztes ACK 'verloren')",
              "Server antwortet in der Nachlaufzeit erneut mit ACK 3 + CRC", ok, f"{a}")

        time.sleep(3.5)  # Nachlaufzeit des Servers abwarten
        saved = os.path.join(srvdir, "upload", "robust.txt")
        if not os.path.exists(saved):
            saved = os.path.join(srvdir, "robust.txt")
        ok = os.path.exists(saved) and open(saved, "rb").read() == content
        check("A16 gespeicherte Datei", "Inhalt identisch, Duplikat nicht doppelt geschrieben", ok,
              f"Datei gefunden: {os.path.exists(saved)}")

        a = send_recv(start_packet(random.randint(1, 65535), "robust2.txt", 3))
        ok = len(a) == 1 and a[0][1] == 0
        check("A17 neue Session nach Ende der alten", "Server nimmt neuen Client an (ACK 0)", ok, f"{a}")
    finally:
        server.kill()
        server.wait()
        log.close()


# ------------------------------------------------------------------ Teil B: Client
def run_client(root, work, port, fname, behaviour):
    """Startet den echten Client gegen einen Fake-Server; behaviour(sock, pkt, addr, state) beantwortet Pakete."""
    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    sock.bind(("127.0.0.1", port))
    client = subprocess.Popen([os.path.join(root, "filetransfer"), "client", "127.0.0.1", str(port), fname],
                              cwd=work, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    state = {"received": []}
    sock.settimeout(0.2)
    t_end = time.time() + 60
    while client.poll() is None and time.time() < t_end:
        try:
            pkt, addr = sock.recvfrom(4096)
        except socket.timeout:
            continue
        state["received"].append(pkt)
        behaviour(sock, pkt, addr, state)
    if client.poll() is None:
        client.kill()
    out = client.communicate()[0]
    sock.close()
    return client.returncode, out, state


def test_client(root, work, port):
    print()
    print("=" * 78)
    print("Teil B: Tests gegen den Client (Skript spielt einen fehlerhaften Server)")
    print("=" * 78)
    fname = os.path.join(work, "robust_client.txt")
    content = b"01234"
    with open(fname, "wb") as f:
        f.write(content)

    # B1: Server antwortet immer mit falscher Session-ID
    def wrong_session(sock, pkt, addr, st):
        s, nr = struct.unpack(">HB", pkt[:3])
        sock.sendto(ack_packet((s + 1) % 65536, nr), addr)

    print("(B1 dauert ca. 20 s: 1 + 10 Wiederholungen mit wachsendem Timeout)")
    t = time.time()
    rc, out, st = run_client(root, work, port, fname, wrong_session)
    n = len(st["received"])
    ok = rc != 0 and n == 11
    check("B1 alle ACKs mit falscher Session-ID",
          "ACKs ignoriert, Startpaket 1 + 10 mal gesendet, dann Abbruch mit Fehlermeldung", ok,
          f"{n} Pakete empfangen, Exitcode {rc}, Dauer {time.time() - t:.1f} s")

    # B2: falsche/duplizierte ACKs werden ignoriert, danach korrektes ACK; am Ende falsche CRC
    def tricky(sock, pkt, addr, st):
        s, nr = struct.unpack(">HB", pkt[:3])
        if nr == 0:
            sock.sendto(ack_packet(s, 0), addr)
        elif nr == 1 and not st.get("tricked"):
            st["tricked"] = True
            sock.sendto(ack_packet(s, 0), addr)          # altes ACK
            sock.sendto(ack_packet(s, 7), addr)          # falsche Nummer
            sock.sendto(ack_packet(s ^ 0xFFFF, 1), addr)  # fremde Session
            sock.sendto(b"\x00", addr)                   # Muell
        elif nr == 1:
            sock.sendto(ack_packet(s, 1), addr)
        elif nr == 2:
            sock.sendto(ack_packet(s, 2, crc=0xDEADBEEF), addr)  # falsche Server-CRC

    rc, out, st = run_client(root, work, port, fname, tricky)
    nr1 = sum(1 for p in st["received"] if p[2] == 1)
    ok = nr1 == 2
    check("B2 falsche ACKs (alte Nr., falsche Nr., fremde Session, Muell) auf Datenpaket 1",
          "alle ignoriert -> Timeout -> Paket 1 genau einmal wiederholt", ok, f"Paket 1 wurde {nr1} mal gesendet")
    ok = rc != 0 and "FEHLER" in out
    check("B3 Server meldet im letzten ACK eine falsche CRC",
          "Client erkennt CRC-Fehler und meldet Misserfolg", ok,
          f"Exitcode {rc}, Ausgabe enthaelt 'FEHLER': {'FEHLER' in out}")


if __name__ == "__main__":
    if len(sys.argv) < 3:
        print(__doc__)
        sys.exit(1)
    root, work = os.path.abspath(sys.argv[1]), os.path.abspath(sys.argv[2])
    port = int(sys.argv[3]) if len(sys.argv) > 3 else 3400
    os.makedirs(work, exist_ok=True)
    test_server(root, work, port)
    test_client(root, work, port + 1)
    print()
    print(f"Ergebnis: {sum(results)} von {len(results)} Tests verhalten sich wie erwartet.")
