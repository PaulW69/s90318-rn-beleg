Paul Wucherpfennig
S-Nummer: s90318

Beleg Dateitransfer

Kompilieren:
./make.sh

Starten
./filetransfer server <port>
./filetransfer client <host> <port> <datei>



Implementiert:

* Protokoll nach Beleg-Protokoll.md mit Stop-and-Wait (ARQ-Klasse SW)
* Startpaket mit Dateiname, Dateilaenge und CRC32C; Paketnummern modulo 256
* Timeout: Startwert 1 s, Anpassung wie bei TCP (SRTT/RTTVAR, Klasse TimeoutCalculation), Verdopplung bei Timeout
* max. 10 Wiederholungen je Paket, danach Abbruch mit Fehlermeldung
* Gesamt-CRC32C ueber die Datei; der Server schickt seine CRC im letzten ACK, der Client vergleicht
* Server beantwortet nach dem Ende noch 3 s lang wiederholte letzte Pakete
* Anzeige der Datenrate am Client (jede Sekunde und am Ende)
* CRC-Variante: CRC-32C (Castagnoli)

Nicht implementiert:

* Go-Back-N: Eine angegebene Fenstergroesse wird ignoriert, es wird immer Stop-and-Wait verwendet.



Tests

Alle Tests wurden mit einer 40.000 Byte Datei durchgefuehrt.

Szenario                                            Ergebnis

Client + Server ohne Fehlersimulation               funktioniert: 0,02 s, 0 Wiederholungen

Client + Server mit Fehlersimulation                funktioniert: 2,38 s (16,4 KB/s), 6 Wiederholungen

Client + Server ueber Hochschulproxy                funktioniert: 6,74 s (5,8 KB/s), 8 Wiederholungen

Client + Hochschulserver ohne Fehlersimulation      funktioniert: 1,04 s (37,6 KB/s), 1 Wiederholung

Client + Hochschulserver mit Fehlersimulation       funktioniert: 7,15 s (5,5 KB/s), 10 Wiederholungen