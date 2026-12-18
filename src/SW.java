import java.net.DatagramPacket;
import java.nio.ByteBuffer;
import java.nio.charset.StandardCharsets;
import java.util.Arrays;
import java.util.logging.Level;
import java.util.zip.CRC32C;
import utils.Socket;
import utils.TimeoutException;


// Stop-and-Wait: immer nur ein Paket unterwegs, das naechste wird erst nach dem ACK gesendet.

public class SW extends ARQAbst{

    private static final int MAX_RETRIES = 10;     // max. 10 Wiederholungen
    private static DatagramPacket pendingStart;    // Start-Paket eines neuen Clients

    private final TimeoutCalculation tc = new TimeoutCalculation();
    private boolean locked = false;                // Server: Start empfangen, Session fest
    private int lastAckNr = -1;                    // Server: zuletzt bestätigte Paketnummer
    private Integer ackCrc = null;                 // Server: CRC, die ins ACK mit der Nr. ackCrcNr soll
    private int ackCrcNr = -1;

    public SW(Socket socket, int sessionID) {
        super(socket, sessionID);
    }

    public SW(Socket socket) {
        super(socket);
    }

    @Override
    // Server: wartet auf das nächste Paket, schickt das ACK und gibt die Nutzdaten zurück
    public byte[] data_ind_req(int... values) throws TimeoutException {
        ackCrc = values.length > 0 ? Integer.valueOf(values[0]) : null;
        ackCrcNr = pNr;
        while (true) {
            socket.setTimeout(locked ? receiveTimeout : 0);   // auf das Start-Paket unbegrenzt warten
            DatagramPacket dataPacket;

            if (!locked && pendingStart != null) {
                dataPacket = pendingStart;
                pendingStart = null;
            } else {
                dataPacket = socket.receivePacket();          // TimeoutException geht nach oben
            }
            // Pakete ohne Nutzdaten ignorieren
            if (dataPacket.getLength() <= headerSize) continue;

            if (!locked) {
                if (!checkStart(dataPacket)) continue;
                sessionID = getSessionID(dataPacket);         // Session vom Client übernehmen
                locked = true;
                pNr = 0;
                ackCrcNr = 0;
            } else if (getSessionID(dataPacket) != sessionID) {
                continue;                                     // fremde Session
            }

            // erwartetes Paket -> bestätigen und weitergeben; Duplikat -> nur nochmal ACK
            int nr = getPacketNr(dataPacket);
            if (nr == pNr) {
                sendAck(nr);
                lastAckNr = nr;
                pNr = (pNr + 1) % pNumbers;
                return extractData(dataPacket, dataPacket.getLength());
            } else if (nr == lastAckNr) {
                sendAck(nr);
                logger.log(Level.FINER, "Server-SW: duplicate " + nr + ", ACK again");
            }
        }
    }

    @Override
    // Client: sendet ein Paket und wartet auf das ACK, bei Timeout bis zu 10 Mal nochmal
    public boolean data_req(byte[] hlData, int hlSize, boolean lastTransmission) {
        byte[] data = generateDataPacket(hlData, hlSize);
        for (int attempt = 0; attempt <= MAX_RETRIES; attempt++) {
            if (attempt > 0) {
                retransmissionCounter++;
                logger.log(Level.FINER, "Client-SW: retransmit packet " + pNr + " (" + attempt + ")");
            }
            tc.setStartTime();
            socket.sendPacket(data);

            if (waitForAck(pNr)) {
                if (attempt == 0) tc.updateRto((int) (System.nanoTime() / 1_000_000 - tc.getStartTime()));
                retryCounterStat = Math.max(retryCounterStat, attempt);
                pNr = (pNr + 1) % pNumbers;
                return true;
            }
            tc.updateRto();                                   // Timeout -> RTO verdoppeln
        }
        logger.log(Level.WARNING, "Client-SW: max. retransmissions reached for packet " + pNr);
        return false;
    }

    @Override
    // Server: nach dem letzten ACK noch 3 s warten, falls das ACK verloren ging
    public void closeConnection() {
        if (lastAckNr < 0) return;
        final long hold = 3000;
        long until = System.nanoTime() / 1_000_000 + hold;
        while (true) {
            long remaining = until - System.nanoTime() / 1_000_000;
            if (remaining <= 0) return;
            socket.setTimeout((int) remaining);
            DatagramPacket p;
            try {
                p = socket.receivePacket();
            } catch (TimeoutException e) {
                return;
            }
            if (p.getLength() < headerSize) continue;
            if (getSessionID(p) != sessionID && checkStart(p)) {
                pendingStart = p;
                return;
            }
            if (getSessionID(p) == sessionID && getPacketNr(p) == lastAckNr) {
                sendAck(lastAckNr);
                until = System.nanoTime() / 1_000_000 + hold;
            }
        }
    }

    @Override
    // ACK: Session, Nummer, Fenster; die CRC haengt nur am ACK des letzten Pakets dran
    byte[] generateAckPacket(int packetNr) {
        boolean withCrc = ackCrc != null && packetNr == ackCrcNr;
        ByteBuffer b = ByteBuffer.allocate(headerSizeAck + (withCrc ? 4 : 0));
        b.putShort((short) sessionID);
        b.put((byte) packetNr);
        b.put((byte) 1);                                      // Fenstergroesse 1 = Stop-and-Wait
        if (withCrc) b.putInt(ackCrc);
        return b.array();
    }

     @Override
    void sendAck(int nr) {
        socket.sendPacket(generateAckPacket(nr));
    }

    @Override
    // prueft, ob das Paket ein gueltiges Start-Paket ist (Laenge, Nr. 0, "Start", CRC)
    boolean checkStart(DatagramPacket packet) {
        byte[] d = packet.getData();
        int len = packet.getLength();
        if (len < headerSize + 5 + 8 + 2 + 1 + 4) return false;
        if (getPacketNr(packet) != 0) return false;
        if (!"Start".equals(new String(d, headerSize, 5, StandardCharsets.US_ASCII))) return false;
        CRC32C crc = new CRC32C();
        crc.update(d, headerSize, len - headerSize - 4);
        long rx = ByteBuffer.wrap(d, len - 4, 4).getInt() & 0xffffffffL;
        return crc.getValue() == rx;
    }

    @Override
    protected byte[] generateDataPacket(byte[] sendData, int dataSize) {
        ByteBuffer b = ByteBuffer.allocate(headerSize + dataSize);
        b.putShort((short) sessionID);
        b.put((byte) pNr);
        b.put(sendData, 0, dataSize);
        return b.array();
    }

    @Override
    protected void getAckData(DatagramPacket packet) {
        if (packet.getLength() >= headerSizeAck + 4) {
            backData = ByteBuffer.wrap(packet.getData(), headerSizeAck, 4).getInt();
        }
    }

    @Override
    protected int getPacketNr(DatagramPacket packet) {
        return packet.getData()[2] & 0xff;
    }

    @Override
    protected int getSessionID(DatagramPacket packet) {
        byte[] d = packet.getData();
        return ((d[0] & 0xff) << 8) | (d[1] & 0xff);
    }

    @Override
    // wartet bis zum Ablauf des RTO auf das passende ACK; true = ACK da, false = Timeout
    protected boolean waitForAck(int packetNr) {
        while (true) {
            long now = System.nanoTime() / 1_000_000;
            if (tc.checkRto(now)) return false;               // RTO abgelaufen
            socket.setTimeout((int) Math.max(1, tc.getRto() - (now - tc.getStartTime())));
            DatagramPacket ackPacket;
            try {
                ackPacket = socket.receivePacket();
            } catch (TimeoutException e) {
                return false;
            }
            if (ackPacket.getLength() < headerSizeAck) continue;
            if (getSessionID(ackPacket) != sessionID || getPacketNr(ackPacket) != packetNr) continue;   // falsche ACKs ignorieren
            getAckData(ackPacket);
            return true;
        }
    }

    // aus dem Klassendiagramm: Nutzdaten ohne Header aus dem Paket holen
    private byte[] extractData(DatagramPacket p, int len) {
        return Arrays.copyOfRange(p.getData(), headerSize, len);
    }
}