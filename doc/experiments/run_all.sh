#!/bin/bash
# Fuehrt die Messungen fuer Punkt 8 der Belegaufgabe aus.
#
#   ./run_all.sh                 alle Experimente (8.1, 8.2, 8.5, 8.6, 8.7, 8.8) + Diagramme
#   ./run_all.sh delay loss      nur einzelne Experimente
#
# Experimente: delay (8.1), loss (8.2), size (8.5), asym (8.6), timeout (8.7), robust (8.8)
# 8.9 (Big-Endian/Wireshark) -> ./capture.sh
#
# Ergebnisse: data/*.dat (Rohdaten + Mittelwerte), plots/*.png
# Einstellungen ueber Umgebungsvariablen, z.B.: SEEDS="1 2 3" SRV_PORT=3400 ./run_all.sh

export LC_ALL=C
HERE="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"

# Projektordner suchen (der Ordner, in dem 'filetransfer' liegt), egal ob experiments/ oder doc/experiments/
ROOT="$HERE"
while [ "$ROOT" != "/" ] && [ ! -f "$ROOT/filetransfer" ]; do ROOT="$(dirname "$ROOT")"; done
if [ ! -f "$ROOT/filetransfer" ]; then
  echo "Fehler: Projektordner mit 'filetransfer' nicht gefunden. Lege diesen Ordner in dein sXXXXX-Verzeichnis." >&2
  exit 1
fi

SRV_PORT=${SRV_PORT:-3400}
PROXY_PORT=${PROXY_PORT:-3340}
SEEDS=${SEEDS:-"1 2 3"}
MAX_RUN=${MAX_RUN:-45}          # max. Sekunden pro Uebertragung

DATA="$HERE/data"; WORK="$HERE/work"; BUILD="$HERE/build"
mkdir -p "$DATA" "$WORK/srv" "$WORK/files" "$BUILD"

SERVER_PID=""
cleanup() {
  [ -n "$SERVER_PID" ] && kill "$SERVER_PID" 2>/dev/null
  [ -n "$PROXY_PID" ] && kill "$PROXY_PID" 2>/dev/null
}
trap cleanup EXIT INT TERM

log() { echo "[$(date +%H:%M:%S)] $*"; }

build() {
  log "Baue Projekt (make.sh) und SeedProxy"
  chmod +x "$ROOT/make.sh" "$ROOT/filetransfer" 2>/dev/null
  (cd "$ROOT" && ./make.sh) || { echo "make.sh fehlgeschlagen" >&2; exit 1; }
  javac -d "$BUILD" "$HERE/SeedProxy.java" || exit 1
}

start_server() {
  rm -rf "$WORK/srv/upload"
  (cd "$WORK/srv" && exec "$ROOT/filetransfer" server "$SRV_PORT" > "$WORK/server.log" 2>&1) &
  SERVER_PID=$!
  sleep 1.5
}

stop_server() {
  [ -n "$SERVER_PID" ] && kill "$SERVER_PID" 2>/dev/null && wait "$SERVER_PID" 2>/dev/null
  SERVER_PID=""
}

# Testdatei mit Zufallsinhalt anlegen: mkfile <bytes> -> gibt Pfad aus
mkfile() {
  local f="$WORK/files/test_$1.bin"
  [ -f "$f" ] && [ "$(stat -c %s "$f")" = "$1" ] || head -c "$1" /dev/urandom > "$f"
  echo "$f"
}

# Ein Messlauf: measure <datei> <verlust_hin> <verlust_rueck> <delay_ms> <seed>
# Ergebnis in $RES: "<sekunden> <wiederholungen>"  oder  "FAIL FAIL"
measure() {
  local f=$1 lh=$2 lr=$3 d=$4 seed=$5
  java -cp "$BUILD" SeedProxy "$PROXY_PORT" "$lh" "$lr" "$d" localhost "$SRV_PORT" "$seed" > /dev/null 2>&1 &
  PROXY_PID=$!
  sleep 0.7
  local out
  out=$(cd "$WORK" && timeout "$MAX_RUN" "$ROOT/filetransfer" client localhost "$PROXY_PORT" "$f" 2>/dev/null | tr '\r' '\n')
  kill "$PROXY_PID" 2>/dev/null; wait "$PROXY_PID" 2>/dev/null; PROXY_PID=""
  rm -rf "$WORK/srv/upload"

  local line
  line=$(echo "$out" | grep "Bytes in" | tail -1 | tr ',' '.')
  if [ -n "$line" ] && echo "$out" | grep -q "Uebertragung korrekt"; then
    RES=$(echo "$line" | sed -E 's/.*Bytes in ([0-9.]+) s.*Wiederholungen: ([0-9]+).*/\1 \2/')
  else
    RES="FAIL FAIL"
    # Nach einem Abbruch haengt der Server evtl. noch in der alten Session -> neu starten
    stop_server; start_server
  fi
}

# Mittelwert/Min/Max des Durchsatzes in KB/s je x-Wert.
# Eingabe: Rohdaten "x seed sekunden wiederholungen", size = Dateigroesse (0 -> x ist die Groesse)
# Ausgabe: "x mittel min max fehlschlaege mittlere_wiederholungen"
aggregate() {
  awk -v size="$2" '
    { k=$1; if (!(k in seen)) { seen[k]=1; order[++m]=k } }
    $3=="FAIL" { fail[k]++; next }
    { s=(size>0?size:$1); t=s/1024/($3>0?$3:0.005); n[k]++; sum[k]+=t; r[k]+=$4;
      if (!(k in mn) || t<mn[k]) mn[k]=t; if (!(k in mx) || t>mx[k]) mx[k]=t }
    END { for (i=1;i<=m;i++) { k=order[i];
            if (n[k]>0) printf "%s %.3f %.3f %.3f %d %.1f\n", k, sum[k]/n[k], mn[k], mx[k], fail[k]+0, r[k]/n[k];
            else        printf "%s NaN NaN NaN %d NaN\n", k, fail[k]+0 } }' "$1"
}

# Wie aggregate, aber fuer die Uebertragungszeit in s (Spalte 1 ist ein Name)
aggregate_time() {
  awk '
    { k=$1; if (!(k in seen)) { seen[k]=1; order[++m]=k } }
    $3=="FAIL" { fail[k]++; next }
    { t=$3; n[k]++; sum[k]+=t; r[k]+=$4;
      if (!(k in mn) || t<mn[k]) mn[k]=t; if (!(k in mx) || t>mx[k]) mx[k]=t }
    END { for (i=1;i<=m;i++) { k=order[i];
            if (n[k]>0) printf "%s %.3f %.3f %.3f %d %.1f\n", k, sum[k]/n[k], mn[k], mx[k], fail[k]+0, r[k]/n[k];
            else        printf "%s NaN NaN NaN %d NaN\n", k, fail[k]+0 } }' "$1"
}

HEADER_TP="# x  durchsatz_mittel[KB/s]  min  max  fehlschlaege  wiederholungen_mittel"

# ---------------------------------------------------------------- 8.1 Durchsatz ueber Delay
exp_delay() {
  local size=${DELAY_SIZE:-20480} f; f=$(mkfile "$size")
  log "8.1 Durchsatz ueber Verzoegerung (0-100 ms, ohne Verlust, $size Byte)"
  : > "$DATA/delay_raw.dat"
  for d in ${DELAYS:-0 20 40 60 80 100}; do
    for s in $SEEDS; do
      measure "$f" 0 0 "$d" "$s"; echo "$d $s $RES" | tee -a "$DATA/delay_raw.dat"
    done
  done
  { echo "# 8.1 Dateigroesse $size Byte, Verlust 0"; echo "$HEADER_TP"; aggregate "$DATA/delay_raw.dat" "$size"; } > "$DATA/delay.dat"
}

# ---------------------------------------------------------------- 8.2 Durchsatz ueber Verlust
exp_loss() {
  local size=${LOSS_SIZE:-5120} f; f=$(mkfile "$size")
  log "8.2 Durchsatz ueber Paketverlust (beide Richtungen, 10 ms, $size Byte)"
  : > "$DATA/loss_raw.dat"
  for p in ${LOSSES:-0 0.1 0.2 0.3 0.4 0.5}; do
    for s in $SEEDS; do
      measure "$f" "$p" "$p" 10 "$s"; echo "$p $s $RES" | tee -a "$DATA/loss_raw.dat"
    done
  done
  { echo "# 8.2 Dateigroesse $size Byte, Delay 10 ms, Verlust p in beide Richtungen"; echo "$HEADER_TP"; aggregate "$DATA/loss_raw.dat" "$size"; } > "$DATA/loss.dat"
}

# ---------------------------------------------------------------- 8.5 Durchsatz ueber Dateigroesse
exp_size() {
  log "8.5 Durchsatz ueber Dateigroesse (10 ms, ohne Verlust)"
  : > "$DATA/size_raw.dat"
  for size in ${SIZES:-1024 10240 102400 512000}; do
    f=$(mkfile "$size")
    for s in $SEEDS; do
      measure "$f" 0 0 10 "$s"; echo "$size $s $RES" | tee -a "$DATA/size_raw.dat"
    done
  done
  { echo "# 8.5 Delay 10 ms, Verlust 0, x = Dateigroesse in Byte"; echo "$HEADER_TP"; aggregate "$DATA/size_raw.dat" 0; } > "$DATA/size.dat"
}

# ---------------------------------------------------------------- 8.6 asymmetrische Stoerungen
exp_asym() {
  local size=${ASYM_SIZE:-51200} f; f=$(mkfile "$size")
  log "8.6 Asymmetrische Stoerungen (10 ms, $size Byte)"
  : > "$DATA/asym_raw.dat"
  # Name: hin/rueck
  for cfg in ${ASYM_CFGS:-"0/0" "0.2/0" "0/0.2"}; do
    lh=${cfg%/*}; lr=${cfg#*/}
    for s in $SEEDS; do
      measure "$f" "$lh" "$lr" 10 "$s"; echo "$cfg $s $RES" | tee -a "$DATA/asym_raw.dat"
    done
  done
  { echo "# 8.6 Delay 10 ms, $size Byte, x = Verlust hin/rueck"; echo "$HEADER_TP"; aggregate "$DATA/asym_raw.dat" "$size"; } > "$DATA/asym.dat"
}

# ---------------------------------------------------------------- 8.7 starres vs. dynamisches Timeout
exp_timeout() {
  if ! grep -q FIXED_RTO "$ROOT/src/TimeoutCalculation.java"; then
    log "8.7 uebersprungen: src/TimeoutCalculation.java hat keinen FIXED_RTO-Schalter."
    log "    Kopiere patch/TimeoutCalculation.java nach src/ und starte erneut."
    return
  fi
  local size=${TIMEOUT_SIZE:-204800} p=${TIMEOUT_LOSS:-0.1} f; f=$(mkfile "$size")
  log "8.7 Starres vs. dynamisches Timeout ($size Byte, Verlust $p beide Richtungen, 10 ms)"
  : > "$DATA/timeout_raw.dat"
  for mode in ${TIMEOUT_MODES:-dynamisch fest_1000ms}; do
    for s in $SEEDS; do
      if [ "$mode" = dynamisch ]; then unset FIXED_RTO
      else ms=${mode#fest_}; export FIXED_RTO=${ms%ms}; fi
      measure "$f" "$p" "$p" 10 "$s"; unset FIXED_RTO
      echo "$mode $s $RES" | tee -a "$DATA/timeout_raw.dat"
    done
  done
  { echo "# 8.7 $size Byte, Verlust $p, 10 ms; Werte = Uebertragungszeit in s"
    echo "# modus  zeit_mittel[s]  min  max  fehlschlaege  wiederholungen_mittel"
    aggregate_time "$DATA/timeout_raw.dat"; } > "$DATA/timeout.dat"
}

# ---------------------------------------------------------------- 8.8 Robustheit
exp_robust() {
  log "8.8 Robustheit (kaputte Header, falsche Sessions/Sequenznummern)"
  stop_server
  python3 "$HERE/robust.py" "$ROOT" "$WORK" "$SRV_PORT" | tee "$DATA/robustheit.txt"
  start_server
}

# ---------------------------------------------------------------- main
ALL="delay loss size asym timeout robust"
EXPS="${*:-$ALL}"
for e in $EXPS; do
  case " $ALL " in *" $e "*) ;; *) echo "Unbekanntes Experiment: $e (moeglich: $ALL)" >&2; exit 1;; esac
done

build
start_server
START=$(date +%s)
for e in $EXPS; do "exp_$e"; done
stop_server
log "Messungen fertig nach $(( $(date +%s) - START )) s"

"$HERE/plots.sh"
