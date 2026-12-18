import java.io.BufferedInputStream;
import java.io.BufferedOutputStream;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.IOException;
import java.nio.ByteBuffer;
import java.nio.charset.StandardCharsets;
import java.util.Arrays;
import java.util.Random;
import java.util.logging.Level;
import java.util.logging.Logger;
import java.util.zip.CRC32C;
import java.util.zip.CheckedInputStream;
import java.util.zip.CheckedOutputStream;
import utils.Socket;
import utils.TimeoutException;

public class FileTransfer implements FT {

    private static final String NAME_REGEX = "[a-zA-ZäöüßÄÖÜ0-9_\\-.]+";
    private static final long MAX_FILE_SIZE = 1L << 40;   // 1 TB

    private ARQ myARQ;
    private Socket socket;

    Logger logger;

    private String fileName;      // Client: zu sendende Datei
    private String dir;           // Server: Zielverzeichnis
    private String startName;     // Server: Dateiname aus dem Startpaket
    private long startLength;     // Server: Dateilänge aus dem Startpaket
    private String outName;       // Server: tatsächlicher Name der gespeicherten Datei
    private int crc;              // selbst berechnete CRC über die Gesamtdatei
    private int lastLen;          // Länge der zuletzt von der ARQ-Schicht gelieferten Daten
    private long fileSize, done, startTime, lastTime, lastDone;   // für die Datenrate

    // Server Konstruktor
    public FileTransfer(Socket socket, String dir) {
        this.socket = socket;
        this.dir = dir;
        myARQ = new SW(socket);
        logger = Logger.getLogger(Logger.GLOBAL_LOGGER_NAME);
        logger.log(Level.CONFIG, "Server-FT: " + dir);
        printVersion();
    }

    // Client-Konstruktor
    public FileTransfer(String host, Socket socket, String fileName, byte arq) {
        this.fileName = fileName;
        myARQ = new SW(socket, new Random().nextInt(65536));   // Session per Zufall
        logger = Logger.getLogger(Logger.GLOBAL_LOGGER_NAME);
        logger.log(Level.CONFIG, "FileTransfer: " + arq + " " + fileName + " " + host);
        printVersion();
    }

    @Override
    // Server: Start-Paket abwarten, Daten in die Datei schreiben, am Ende die CRCs vergleichen
    public boolean file_init() throws IOException {
        byte[] buf = new byte[65536];

        do {
            myARQ = new SW(socket);
            while (!getDataFromArq(myARQ, buf, new int[0])) { }
        } while (!readStartPacket(Arrays.copyOf(buf, lastLen)));

        CheckedOutputStream out = setFileOut();
        logger.log(Level.INFO, "Server-FT: " + startName + " -> " + outName + " (" + startLength + " Bytes)");
        done = 0;
        startTime = System.currentTimeMillis();

        try {
            // Datenpakete
            while (done < startLength) {
                if (!getDataFromArq(myARQ, buf, new int[0])) {
                    logger.log(Level.WARNING, "Server-FT: timeout during transfer");
                    return false;
                }
                if (lastLen > startLength - done) return false;
                out.write(buf, 0, lastLen);
                done += lastLen;
            }
            crc = (int) out.getChecksum().getValue();

            if (!getDataFromArq(myARQ, buf, new int[] { crc }) || lastLen != 4) return false;
        } finally {
            out.close();
        }
        myARQ.closeConnection();

        printTime(true);
        return printCRC(Arrays.copyOf(buf, 4));
    }

    @Override
    // Client: Datei prüfen, Start-Paket, Datenpakete und zuletzt die CRC senden
    public boolean file_req() throws IOException {
        File f = new File(fileName);
        if (!f.isFile()) {
            logger.log(Level.SEVERE, "Datei nicht gefunden: " + fileName);
            return false;
        }
        String name = f.getName();
        if (!name.matches(NAME_REGEX) || name.matches("\\.+") || name.getBytes(StandardCharsets.UTF_8).length > 255) {
            logger.log(Level.SEVERE, "Ungueltiger Dateiname: " + name);
            return false;
        }
        fileSize = f.length();
        if (fileSize > MAX_FILE_SIZE) {
            logger.log(Level.SEVERE, "Datei zu gross (max. 1 TB)");
            return false;
        }
        done = 0;
        startTime = lastTime = System.currentTimeMillis();

        // Startpaket
        byte[] start = generateStartPacket(name, fileSize);
        if (!myARQ.data_req(start, start.length, false)) return false;
        logger.log(Level.CONFIG, "Client-FT: Start send");

        // Datenpakete, die CRC wird beim Lesen mitberechnet
        byte[] buf = new byte[myARQ.getMTU()];
        try (CheckedInputStream in = new CheckedInputStream(
                new BufferedInputStream(new FileInputStream(f)), new CRC32C())) {
            int n;
            while ((n = in.readNBytes(buf, 0, buf.length)) > 0) {
                if (!myARQ.data_req(buf, n, false)) return false;
                done += n;
                printTime(false);
            }
            crc = (int) in.getChecksum().getValue();
        }

        // letztes Paket: nur die CRC
        byte[] crcData = ByteBuffer.allocate(4).putInt(crc).array();
        if (!myARQ.data_req(crcData, 4, true)) return false;

        printTime(true);
        // die CRC des Servers kommt im letzten ACK
        return printCRC(ByteBuffer.allocate(4).putInt(myARQ.getBackData()).array());
    }

    // Server: legt die Zieldatei an (test.gif, test1.gif, test2.gif ...), die CRC wird beim Schreiben berechnet
    private CheckedOutputStream setFileOut() throws IOException {
        File folder = (dir == null || dir.isEmpty()) ? null : new File(dir);
        if (folder != null) folder.mkdirs();

        int dot = startName.lastIndexOf('.');
        String base = dot > 0 ? startName.substring(0, dot) : startName;
        String ext = dot > 0 ? startName.substring(dot) : "";

        File f = new File(folder, startName);
        int i = 0;
        while (!f.createNewFile()) {
            i++;
            f = new File(folder, base + i + ext);
        }
        outName = f.getName();
        return new CheckedOutputStream(new BufferedOutputStream(new FileOutputStream(f)), new CRC32C());
    }

    // false: aktuelle Datenrate (höchstens einmal pro Sekunde), true: Gesamtwert
    private void printTime(boolean end) {
        long now = System.currentTimeMillis();
        if (end) {
            double sec = Math.max(0.001, (now - startTime) / 1000.0);
            System.out.printf("%n%d Bytes in %.2f s = %.1f KB/s (Wiederholungen: %d)%n",
                    done, sec, done / 1024.0 / sec, myARQ.getRetransmissionCounter());
        } else if (now - lastTime >= 1000) {
            double rate = (done - lastDone) / 1024.0 / ((now - lastTime) / 1000.0);
            int percent = fileSize == 0 ? 100 : (int) (done * 100 / fileSize);
            System.out.printf("\r%3d%%  %d KB  %.1f KB/s", percent, done / 1024, rate);
            lastTime = now;
            lastDone = done;
        }
    }

    // Startpaket: "Start", Dateilänge, Länge des Namens, Name, CRC32 ab "Start" bis Dateiname
    private byte[] generateStartPacket(String name, long length) {
        byte[] nb = name.getBytes(StandardCharsets.UTF_8);
        ByteBuffer b = ByteBuffer.allocate(5 + 8 + 2 + nb.length + 4);
        b.put("Start".getBytes(StandardCharsets.US_ASCII));
        b.putLong(length);
        b.putShort((short) nb.length);
        b.put(nb);
        CRC32C c = new CRC32C();
        c.update(b.array(), 0, b.position());
        b.putInt((int) c.getValue());
        return b.array();
    }

    // vergleicht die empfangene CRC mit der selbst berechneten
    private boolean printCRC(byte[] data) {
        int other = ByteBuffer.wrap(data).getInt();
        boolean ok = other == crc;
        System.out.printf("CRC32C lokal: %08x, Gegenstelle: %08x -> %s%n", crc, other,
                ok ? "Uebertragung korrekt" : "FEHLER: CRC stimmt nicht");
        return ok;
    }

    private void printVersion() {
        logger.log(Level.INFO, "FileTransfer: Stop-and-Wait, CRC-32C (Castagnoli)");
    }

    // Server: prüft Länge und Name im Startpaket
    private boolean readStartPacket(byte[] d) {
        ByteBuffer b = ByteBuffer.wrap(d);
        long length = b.getLong(5);
        int nameLen = b.getShort(13) & 0xffff;
        if (length < 0 || length > MAX_FILE_SIZE) return false;
        if (nameLen < 1 || nameLen > 255 || d.length != 5 + 8 + 2 + nameLen + 4) return false;

        String name = new String(d, 15, nameLen, StandardCharsets.UTF_8);
        if (!name.matches(NAME_REGEX) || name.matches("\\.+")) {
            logger.log(Level.WARNING, "Server-FT: invalid file name in start packet");
            return false;
        }
        startName = name;
        startLength = length;
        return true;
    }

    // holt die nächsten Daten von der ARQ-Schicht in buf
    private boolean getDataFromArq(ARQ arq, byte[] buf, int[] values) {
        try {
            byte[] data = arq.data_ind_req(values);
            System.arraycopy(data, 0, buf, 0, data.length);
            lastLen = data.length;
            return true;
        } catch (TimeoutException e) {
            return false;
        }
    }
}