#!/bin/bash
# 8.9 Big-Endian-Pruefung: zeichnet eine Uebertragung auf (tcpdump, braucht root) und zeigt das Startpaket.
# Die Datei data/bigendian.pcap kann danach in Wireshark geoeffnet werden (Screenshot fuer die Doku).
#
#   sudo ./capture.sh
#
# Ohne root: Wireshark selbst starten, Interface "lo" (Loopback), Filter: udp.port == 3400,
# dann in einem zweiten Terminal:  ./capture.sh --nocapture

export LC_ALL=C
HERE="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
ROOT="$HERE"
while [ "$ROOT" != "/" ] && [ ! -f "$ROOT/filetransfer" ]; do ROOT="$(dirname "$ROOT")"; done
PORT=${SRV_PORT:-3400}
WORK="$HERE/work"; DATA="$HERE/data"
mkdir -p "$WORK/srv_cap" "$DATA"

SIZE=51200   # = 0x000000000000C800 -> im Startpaket muss "00 00 00 00 00 00 c8 00" stehen
FILE="$WORK/bigendian.bin"
head -c $SIZE /dev/urandom > "$FILE"

CAP=1; [ "$1" = "--nocapture" ] && CAP=0
if [ $CAP = 1 ]; then
  if ! command -v tcpdump > /dev/null || [ "$(id -u)" != 0 ]; then
    echo "tcpdump nicht vorhanden oder kein root -> starte mit 'sudo ./capture.sh' oder nutze Wireshark + '--nocapture'"
    exit 1
  fi
  tcpdump -i lo -U -w "$DATA/bigendian.pcap" udp port $PORT > /dev/null 2>&1 &
  TCPDUMP=$!
  sleep 1
fi

(cd "$WORK/srv_cap" && exec "$ROOT/filetransfer" server $PORT > /dev/null 2>&1) &
SRV=$!
sleep 1.5
(cd "$WORK" && "$ROOT/filetransfer" client localhost $PORT "$FILE" 2>/dev/null | tr '\r' '\n' | grep -E "Bytes in|CRC")
sleep 1
kill $SRV 2>/dev/null

if [ $CAP = 1 ]; then
  sleep 1; kill $TCPDUMP 2>/dev/null; wait $TCPDUMP 2>/dev/null
  chmod a+r "$DATA/bigendian.pcap"
  echo
  echo "Aufzeichnung: data/bigendian.pcap (in Wireshark oeffnen)"
  echo "Erstes Paket (Startpaket) als Hexdump:"
  tcpdump -r "$DATA/bigendian.pcap" -X -c 1 2>/dev/null | tee "$DATA/bigendian_startpaket.txt"
fi

cat <<EOF

So liest du das Startpaket (im Hexdump nach 20 Byte IP- und 8 Byte UDP-Header, in Wireshark unter "Data"):
  Byte 0-1   Session-ID
  Byte 2     Paketnummer (00)
  Byte 3-7   "Start" = 53 74 61 72 74
  Byte 8-15  Dateilaenge $SIZE = 0x$(printf '%016x' $SIZE)
             -> erwartet: $(printf '%016x' $SIZE | sed 's/../& /g')  (hoechstwertiges Byte zuerst = Big-Endian)
             (bei Little-Endian stuende dort: $(printf '%016x' $SIZE | sed 's/../&\n/g' | tac | tr '\n' ' '))
  Byte 16-17 Laenge des Dateinamens (00 0d = 13 fuer "bigendian.bin")
  danach     Dateiname, dann CRC32C (4 Byte, ebenfalls Big-Endian)
EOF
