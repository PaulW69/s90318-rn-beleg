#!/bin/bash
# Erzeugt aus data/*.dat die Diagramme in plots/ (Messwerte mit Fehlerbalken + Theoriekurven).
# Kann jederzeit separat aufgerufen werden: ./plots.sh
# Theorie-Parameter (siehe README.md, Abschnitt Theorie) koennen per Umgebungsvariable geaendert werden:
#   N=10 (Fenster fuer GBN/SR-Theorie), RTO_MIN=100, RTO_START=1000, RTO_MAX=2000, MTU=1400

export LC_ALL=C
HERE="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
DATA="$HERE/data"; PLOTS="$HERE/plots"
mkdir -p "$PLOTS"

command -v gnuplot > /dev/null || { echo "gnuplot nicht installiert -> keine Diagramme (sudo apt install gnuplot)"; exit 0; }

N=${N:-10}; RTO_MIN=${RTO_MIN:-100}; RTO_START=${RTO_START:-1000}; RTO_MAX=${RTO_MAX:-2000}; MTU=${MTU:-1400}

if gnuplot -e "set terminal pngcairo" 2>/dev/null; then TERM_GP="pngcairo size 900,560 font 'Sans,11'"; else TERM_GP="png size 900,560"; fi

# Dateigroesse aus dem Kopf einer .dat-Datei lesen ("... Dateigroesse 51200 Byte ...")
size_of() { grep -o 'Dateigroesse [0-9]*' "$1" 2>/dev/null | head -1 | awk '{print $2}'; }
size_of2() { grep -o '[0-9]* Byte' "$1" 2>/dev/null | head -1 | awk '{print $1}'; }

# t0 = gemessene Zeit pro Paket ohne Verzoegerung [ms] (aus 8.1 bei 0 ms), sonst 1 ms
T0=1
if [ -f "$DATA/delay_raw.dat" ]; then
  S=$(size_of "$DATA/delay.dat"); S=${S:-51200}
  T0=$(awk -v size="$S" -v mtu="$MTU" '$1==0 && $3!="FAIL" {s+=$3; n++}
        END { if (n>0) { pk=int((size+mtu-1)/mtu)+2; v=s/n*1000/pk; if (v<0.05) v=0.05; printf "%.3f", v } else print 1 }' "$DATA/delay_raw.dat")
fi
echo "Theorie-Parameter: t0=${T0} ms pro Paket, N=$N, RTO_min=$RTO_MIN ms, RTO_start=$RTO_START ms"

# gemeinsame gnuplot-Definitionen (Theorie)
read -r -d '' COMMON <<EOF
set terminal $TERM_GP
set termoption noenhanced
pos(x,v) = x < 0 ? NaN : v
set grid
set key top right box opaque
set datafile missing "NaN"
t0 = $T0; N = $N; Rmin = $RTO_MIN; Rstart = $RTO_START; Rmax = $RTO_MAX; mtu = $MTU
npk(size) = ceil(size/(1.0*mtu)) + 2                 # Datenpakete + Start + CRC
rtt(d) = 2.0*d + t0                                  # mittlere RTT [ms] bei Delay d je Richtung
min(a,b) = a < b ? a : b
max(a,b) = a > b ? a : b
q(ph,pr) = (1-ph)*(1-pr)                             # P(Versuch erfolgreich)
# erwartete Wartezeit durch Timeouts pro Paket [ms], RTO verdoppelt sich je Timeout (max. Rmax), max. 10 Wiederholungen
waste(qq,R0) = sum [k=1:10] (1-qq)**k * min(Rmax, R0*2**(k-1))
# erwartete Zeit fuer die ganze Datei [ms] bei Stop-and-Wait
tsw(size,d,ph,pr) = (rtt(d) + waste(q(ph,pr),Rstart)) + (npk(size)-1)*(rtt(d) + waste(q(ph,pr),Rmin))
thr_sw(size,d,ph,pr) = size/1024.0 / (tsw(size,d,ph,pr)/1000.0)        # KB/s
# GBN ohne Verlust: bis zu N Pakete pro RTT, begrenzt durch die Paketverarbeitungszeit t0
thr_gbn0(size,d) = size/1024.0 / (npk(size)*max(t0, rtt(d)/N)/1000.0)
# Lehrbuchformeln (Stallings) mit W = 1+2a = rtt/t0, P = Fehlerwahrscheinlichkeit eines Versuchs
W(d) = rtt(d)/t0
eta_gbn(P,d) = N >= W(d) ? (1-P)/(1+(W(d)-1)*P) : N*(1-P)/(W(d)*(1-P+N*P))
eta_sr(P,d)  = N >= W(d) ? (1-P) : N*(1-P)/W(d)
lp(size) = size/(1.0*npk(size))                      # mittlere Nutzlast pro Paket
thr_eta(eta,size) = eta * lp(size)/1024.0 / (t0/1000.0)
EOF

# ---------------------------------------------------------------- 8.1
if [ -f "$DATA/delay.dat" ]; then
  S=$(size_of "$DATA/delay.dat"); S=${S:-51200}
  gnuplot <<EOF
$COMMON
set output "$PLOTS/delay.png"
set title "8.1 Durchsatz ueber Verzoegerung (ohne Verlust, $S Byte)"
set xlabel "Verzoegerung je Richtung [ms]"; set ylabel "Durchsatz [KB/s]"
set logscale y
set xrange [-2:102]
set samples 200
plot "$DATA/delay.dat" using 1:2:3:4 with yerrorbars pt 7 lc rgb "#1f77b4" title "SW gemessen (3 Seeds)", \
     pos(x, thr_sw($S,x,0,0)) lw 2 lc rgb "#1f77b4" title "SW Theorie", \
     pos(x, thr_gbn0($S,x)) lw 2 dt 2 lc rgb "#d62728" title sprintf("GBN/SR Theorie (N=%d)", N)
EOF
  echo "plots/delay.png"
fi

# ---------------------------------------------------------------- 8.2
if [ -f "$DATA/loss.dat" ]; then
  S=$(size_of2 "$DATA/loss.dat"); S=${S:-51200}
  gnuplot <<EOF
$COMMON
set output "$PLOTS/loss.png"
set title "8.2 Durchsatz ueber Paketverlust (beide Richtungen, 10 ms, $S Byte)"
set xlabel "Verlustwahrscheinlichkeit p je Richtung"; set ylabel "Durchsatz [KB/s]"
set logscale y
set xrange [-0.02:0.52]
set samples 200
P(p) = 1 - (1-p)**2
plot "$DATA/loss.dat" using 1:2:3:4 with yerrorbars pt 7 lc rgb "#1f77b4" title "SW gemessen (3 Seeds)", \
     pos(x, thr_sw($S,10,x,x)) lw 2 lc rgb "#1f77b4" title "SW Theorie (mit RTO-Modell)", \
     pos(x, thr_eta((1-P(x))/W(10), $S)) lw 1 dt 3 lc rgb "#7f7f7f" title "SW Lehrbuch (1-P)/(1+2a)", \
     pos(x, thr_eta(eta_gbn(P(x),10), $S)) lw 2 dt 2 lc rgb "#d62728" title sprintf("GBN Lehrbuch (N=%d)", N), \
     pos(x, thr_eta(eta_sr(P(x),10), $S)) lw 2 dt 4 lc rgb "#2ca02c" title sprintf("SR Lehrbuch (N=%d)", N)
EOF
  echo "plots/loss.png"
fi

# ---------------------------------------------------------------- 8.5
if [ -f "$DATA/size.dat" ]; then
  gnuplot <<EOF
$COMMON
set output "$PLOTS/size.png"
set title "8.5 Durchsatz ueber Dateigroesse (10 ms, ohne Verlust)"
set xlabel "Dateigroesse [Byte]"; set ylabel "Durchsatz [KB/s]"
set logscale x
set key bottom right
set samples 2000
set xrange [500:2e6]
plot "$DATA/size.dat" using 1:2:3:4 with yerrorbars pt 7 lc rgb "#1f77b4" title "SW gemessen (3 Seeds)", \
     thr_sw(x,10,0,0) lw 2 lc rgb "#1f77b4" title "SW Theorie", \
     mtu/1024.0/(rtt(10)/1000.0) lw 1 dt 2 lc rgb "#7f7f7f" title "Grenzwert ohne Start/CRC (1 Paket pro RTT)"
EOF
  echo "plots/size.png"
fi

# ---------------------------------------------------------------- 8.6
if [ -f "$DATA/asym.dat" ]; then
  S=$(size_of2 "$DATA/asym.dat"); S=${S:-102400}
  # Theoriewert je Konfiguration "hin/rueck" als zusaetzliche Spalte
  grep -v '^#' "$DATA/asym.dat" | awk '{split($1,a,"/"); print $0, a[1], a[2]}' > "$DATA/asym_plot.dat"
  gnuplot <<EOF
$COMMON
set output "$PLOTS/asym.png"
set title "8.6 Asymmetrische Stoerungen (10 ms, $S Byte)"
set xlabel "Verlust Hinweg (Daten) / Rueckweg (ACKs)"; set ylabel "Durchsatz [KB/s]"
set style fill solid 0.5 border -1
set boxwidth 0.5
set yrange [0:*]
set xrange [-0.6:*]
plot "$DATA/asym_plot.dat" using 0:2:xtic(1) with boxes lc rgb "#1f77b4" title "SW gemessen (Mittel)", \
     "" using 0:2:3:4 with yerrorbars pt -1 lc rgb "black" title "min/max (3 Seeds)", \
     "" using 0:(thr_sw($S,10,\$7,\$8)) with points pt 9 ps 2 lc rgb "#d62728" title "SW Theorie"
EOF
  echo "plots/asym.png"
fi

# ---------------------------------------------------------------- 8.7
if [ -f "$DATA/timeout.dat" ]; then
  gnuplot <<EOF
$COMMON
set output "$PLOTS/timeout.png"
set title "8.7 Uebertragungszeit: dynamisches vs. starres Timeout"
set ylabel "Uebertragungszeit [s]"
set key top left
set style fill solid 0.5 border -1
set boxwidth 0.5
set yrange [0:*]
set xrange [-0.6:*]
plot "$DATA/timeout.dat" using 0:2:xtic(1) with boxes lc rgb "#1f77b4" title "Mittelwert", \
     "" using 0:2:3:4 with yerrorbars pt -1 lc rgb "black" title "min/max (3 Seeds)"
EOF
  echo "plots/timeout.png"
fi
