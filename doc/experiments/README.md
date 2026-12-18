# Experimente (Punkt 8 der Belegaufgabe)

Dieser Ordner enthält alles, um die Experimente 8.1–8.9 automatisch durchzuführen und die Diagramme
mit Gnuplot zu erzeugen.

## Einrichtung (einmalig)

1. Diesen Ordner in dein Projekt legen, z. B. `s90318/experiments/` oder `s90318/doc/experiments/`.
   Die Skripte suchen den Projektordner (den mit `filetransfer`) selbst.
2. Für 8.7 (starres Timeout) die Datei `patch/TimeoutCalculation.java` nach `src/` kopieren.
   Ohne gesetzte Umgebungsvariable `FIXED_RTO` verhält sie sich exakt wie deine bisherige Klasse.
   ```bash
   cp patch/TimeoutCalculation.java ../src/      # Pfad ggf. anpassen
   ```
3. Ausführbar machen (falls die Rechte beim Kopieren verloren gegangen sind):
   ```bash
   chmod +x *.sh ../make.sh ../filetransfer
   ```
4. Benötigt: Java, Python 3, Gnuplot (`sudo apt install gnuplot`), für 8.9 Wireshark oder tcpdump.

## Ausführen

```bash
./run_all.sh                 # alle Experimente + Diagramme (Dauer ca. 10 min)
./run_all.sh delay loss      # nur bestimmte Experimente
./plots.sh                   # nur die Diagramme neu zeichnen
sudo ./capture.sh            # 8.9 Big-Endian (oder Wireshark + ./capture.sh --nocapture)
```

Mögliche Experimente für `run_all.sh`: `delay` (8.1), `loss` (8.2), `size` (8.5), `asym` (8.6),
`timeout` (8.7), `robust` (8.8).

Ergebnisse:

| Datei | Inhalt |
|---|---|
| `data/*_raw.dat` | jede einzelne Messung: x-Wert, Seed, Sekunden, Wiederholungen (`FAIL` = Abbruch) |
| `data/delay.dat`, `loss.dat`, `size.dat`, `asym.dat` | Mittelwert, Min, Max des Durchsatzes (KB/s), Anzahl Abbrüche, mittlere Wiederholungen |
| `data/timeout.dat` | dasselbe für die Übertragungszeit in s |
| `data/robustheit.txt` | Protokoll der Robustheitstests (8.8) |
| `data/bigendian.pcap`, `bigendian_startpaket.txt` | Aufzeichnung für 8.9 |
| `plots/*.png` | Diagramme für die Doku |

Einstellungen per Umgebungsvariable, zum Beispiel:

```bash
SEEDS="1 2 3"  SRV_PORT=3400  PROXY_PORT=3340  ./run_all.sh
DELAYS="0 25 50 75 100"  LOSSES="0 0.1 0.2 0.3"  ./run_all.sh delay loss
TIMEOUT_SIZE=2097152  TIMEOUT_MODES="dynamisch fest_1000ms"  ./run_all.sh timeout
N=20 ./plots.sh               # andere Fenstergröße für die GBN/SR-Theorie
```

## Was die Skripte tun

- **`SeedProxy.java`** ist eine Kopie des `ChannelProxy` mit zusätzlichem Seed-Parameter, damit die
  3 Messungen mit verschiedenen Seeds laufen. Die Verzögerung ist (wie beim Original) pro Paket und
  Richtung gleichverteilt zwischen 0 und 2·Delay, im Mittel also Delay; die RTT ist im Mittel 2·Delay.
- **`run_all.sh`** startet deinen Server, für jede Messung einen Proxy (mit Verlust/Delay/Seed) und
  deinen Client. Gemessen wird die vom Client ausgegebene Zeit (`... Bytes in X s`), gezählt wird nur,
  wenn der Client „Uebertragung korrekt“ meldet. Bricht ein Client ab, wird der Server neu gestartet.
- **`plots.sh`** zeichnet Messwerte (Mittelwert, Fehlerbalken = Min/Max der 3 Seeds) und Theoriekurven.
- **`robust.py`** spielt einen fehlerhaften Client gegen deinen Server (Teil A) und einen fehlerhaften
  Server gegen deinen Client (Teil B) und vergleicht das Verhalten mit der FSM.
- **`capture.sh`** zeichnet eine Übertragung auf und zeigt das Startpaket als Hexdump.

## Experimente im Einzelnen

| Nr. | Aufbau | Standardwerte |
|---|---|---|
| 8.1 | Durchsatz über Delay, kein Verlust | 20 KB, Delay 0–100 ms in 20er-Schritten, 3 Seeds (ca. 1 min) |
| 8.2 | Durchsatz über Verlust, 10 ms | 5 KB, p = 0 … 0,5 in 0,1-Schritten, **in beide Richtungen gleich**, 3 Seeds (ca. 3–4 min) |
| 8.3 | Theorie | in `plots.sh`, Herleitung unten |
| 8.4 | Diagramme mit Fehlerbalken | `plots/*.png` |
| 8.5 | Durchsatz über Dateigröße, 10 ms, kein Verlust | 1 KB, 10 KB, 100 KB, 500 KB (ca. 1 min) |
| 8.6 | asymmetrischer Verlust | 50 KB, Hin/Rück: 0/0, 0,2/0, 0/0,2 (ca. 1 min) |
| 8.7 | starres vs. dynamisches Timeout | 200 KB, 10 % Verlust je Richtung, dynamisch vs. fest 1000 ms (ca. 2–3 min) |
| 8.8 | Robustheit | 17 Server- und 3 Client-Tests, siehe `data/robustheit.txt` |
| 8.9 | Big-Endian | Startpaket: Dateilänge 51200 muss als `00 00 00 00 00 00 c8 00` erscheinen |

Hinweis zu 8.2: Bei p = 0,5 in beide Richtungen kommt ein Versuch nur mit (1−0,5)² = 25 % durch.
Mit 1 + 10 Versuchen scheitert ein Paket mit 0,75¹¹ ≈ 4,2 %; bei 6 Paketen (5 KB inkl. Start- und CRC-Paket) bricht die
Übertragung in etwa jedem vierten Lauf ab (`FAIL`). Ein Lauf über 45 s zählt ebenfalls als `FAIL`. Das ist protokollgemäßes Verhalten und gehört so in die Doku.

Tipp: Der Client gibt die Zeit nur mit 2 Nachkommastellen aus. Bei 0 ms Delay (ca. 0,04 s) ist das
grob. Wenn du in `FileTransfer.printTime` `%.2f s` durch `%.3f s` ersetzt, werden die Werte genauer;
die Skripte kommen mit beidem klar.

## Theorie (8.3) – Herleitung für die Doku

Bezeichnungen:

- L = 1400 Byte Nutzdaten pro Paket, n = ⌈Dateigröße / L⌉ Datenpakete, dazu Startpaket und CRC-Paket → n + 2 Pakete
- d = Verzögerung je Richtung, RTT = 2d + t₀
- t₀ = Zeit pro Paket ohne Verzögerung (Senden, Verarbeitung, ACK). Wird aus der Messung von 8.1 bei
  0 ms bestimmt: t₀ = gemessene Zeit / (n + 2).
- p_h, p_r = Verlustwahrscheinlichkeit Hin- bzw. Rückweg; ein Versuch gelingt mit q = (1−p_h)(1−p_r),
  scheitert also mit P = 1 − q
- RTO: Startwert 1000 ms (für das Startpaket), danach max(100 ms, SRTT + 4·RTTVAR); bei 10 ms Delay
  liegt SRTT + 4·RTTVAR unter 100 ms, also RTO_min = 100 ms. Bei jedem Timeout Verdopplung, max. 2000 ms.

**Stop-and-Wait ohne Verlust (8.1, 8.5):** Pro Paket wird genau eine RTT gewartet.

  T_Datei = (n + 2) · (2d + t₀),   Durchsatz = Dateigröße / T_Datei

Für große Dateien gilt Durchsatz → L / RTT, z. B. bei 10 ms: 1400 B / ~21 ms ≈ 65 KB/s.
Bei kleinen Dateien fallen Startpaket und CRC-Paket ins Gewicht (8.5). Der Sägezahn der Theoriekurve
kommt daher, dass jedes angefangene Paket eine volle RTT kostet.

**Stop-and-Wait mit Verlust (8.2, 8.6, 8.7):** Ein Paket braucht k Fehlversuche mit Wahrscheinlichkeit
P^k·q. Jeder Fehlversuch kostet das jeweils aktuelle RTO (Verdopplung). Erwartete Wartezeit durch
Timeouts pro Paket:

  W(R₀) = Σ_{k=1..10} P^k · min(2000 ms, R₀ · 2^(k−1))

  T_Datei = [RTT + W(1000 ms)] + (n + 1) · [RTT + W(100 ms)]

Für das starre Timeout (8.7) ist statt dessen W = Σ P^k · RTO_fest ≈ RTO_fest · P/(1−P).
Beispiel 1 MB, p = 0,1 je Richtung (P = 0,19): ca. 750 Pakete × 0,23 Fehlversuche ≈ 175 Timeouts;
fest 1000 ms → ca. 175 s Wartezeit, dynamisch (≈100 ms, mit Verdopplungen) → ca. 20–30 s.

Für SW ist es egal, ob das Datenpaket oder das ACK verloren geht (8.6): beides kostet ein Timeout,
nur q = (1−p_h)(1−p_r) zählt. 0,2/0 und 0/0,2 sollten also gleich sein.
(Bei GBN wäre der Rückweg weniger kritisch, weil ein späteres kumulatives ACK ein verlorenes ersetzt.)

**Lehrbuchformeln (Stallings) für SW, GBN, SR** mit Fenster N und a = Ausbreitungszeit / Sendezeit,
hier 1 + 2a = RTT / t₀ (so viele Pakete passen in eine RTT):

| Protokoll | N ≥ 1 + 2a | N < 1 + 2a |
|---|---|---|
| SW | (1−P) / (1+2a) | |
| GBN | (1−P) / (1 + 2aP) | N(1−P) / ((1+2a)(1−P+NP)) |
| SR | 1 − P | N(1−P) / (1+2a) |

Durchsatz = Auslastung η · L / t₀. Diese Formeln setzen voraus, dass ein Verlust sofort (nach ca. einer
RTT) erkannt wird. Mit echten Timeouts (100 ms ≫ RTT ≈ 21 ms) ist SW deutlich langsamer; deshalb ist in
`loss.png` zusätzlich die Kurve mit RTO-Modell eingezeichnet. GBN/SR sind nicht implementiert und nur
als theoretischer Vergleich eingezeichnet (Standard N = 10).

**Mögliche Gründe für Abweichungen Messung ↔ Theorie** (für 8.4):

- zufällige Verzögerung im Proxy (gleichverteilt 0…2d) → Streuung, besonders bei wenigen Paketen
- Verluste sind zufällig: bei 50 KB nur ca. 39 Pakete → große Streuung zwischen den Seeds
- nach einem Timeout bleibt das verdoppelte RTO auch für das nächste Paket bestehen, bis wieder eine
  RTT ohne Wiederholung gemessen wurde → Messung langsamer als das Modell
- Startpaket wartet mit RTO = 1 s, wenn es verloren geht
- Zeitauflösung der Client-Ausgabe (10 ms), JVM/Thread-Laufzeiten, Proxy-Threads (Delay wird per
  `Thread.sleep` simuliert, ungenau im ms-Bereich)
- Abbruch nach 10 Wiederholungen bei hohen Verlustraten (`FAIL`) → nicht im Mittelwert enthalten
