import java.net.DatagramPacket;
import java.net.DatagramSocket;
import java.net.InetAddress;
import java.util.Random;

/**
 * Kopie von utils.ChannelProxy fuer die Experimente, zusaetzlich mit Seed-Parameter,
 * damit die Messreihen mit unterschiedlichen (und wiederholbaren) Zufallsfolgen laufen.
 *
 * Aufruf: java SeedProxy proxyPort lossClientToServer lossServerToClient delayMs serverHost serverPort seed
 *
 * Verzoegerung: pro Paket und Richtung gleichverteilt zwischen 0 und 2*delayMs (wie ChannelProxy).
 */
public class SeedProxy {
  static final int MAX_PACKET_SIZE = 65507;
  static double lossC2S = 0.0, lossS2C = 0.0;
  static int avgDelay = 0;
  static Random random = new Random();

  static volatile InetAddress clientAddress = null;
  static volatile int clientPort = -1;

  static synchronized double rnd() { return random.nextDouble(); }

  static boolean simulateWAN(double lossRate) throws InterruptedException {
    if (avgDelay > 0) Thread.sleep((long) (rnd() * 2 * avgDelay));
    return !(rnd() < lossRate);
  }

  public static void main(String[] args) throws Exception {
    if (args.length < 6) {
      System.out.println("Usage: java SeedProxy proxyPort lossC2S lossS2C delayMs serverHost serverPort [seed]");
      return;
    }
    int proxyPort = Integer.parseInt(args[0]);
    lossC2S = Double.parseDouble(args[1]);
    lossS2C = Double.parseDouble(args[2]);
    avgDelay = Integer.parseInt(args[3]);
    InetAddress serverAddress = InetAddress.getByName(args[4]);
    int serverPort = Integer.parseInt(args[5]);
    if (args.length >= 7) random = new Random(Long.parseLong(args[6]));

    DatagramSocket socketServer = new DatagramSocket(proxyPort);   // Seite zum Client
    DatagramSocket socketClient = new DatagramSocket();            // Seite zum Server
    socketServer.setReceiveBufferSize(500000);
    socketClient.setReceiveBufferSize(500000);

    System.out.printf("SeedProxy %d -> %s:%d, loss c2s %.2f, loss s2c %.2f, delay %d ms%n",
        proxyPort, serverAddress.getHostAddress(), serverPort, lossC2S, lossS2C, avgDelay);

    Thread c2s = new Thread(() -> {
      byte[] buf = new byte[MAX_PACKET_SIZE];
      DatagramPacket p = new DatagramPacket(buf, buf.length);
      while (true) {
        try {
          p.setLength(buf.length);
          socketServer.receive(p);
          clientAddress = p.getAddress();
          clientPort = p.getPort();
          p.setAddress(serverAddress);
          p.setPort(serverPort);
          if (simulateWAN(lossC2S)) socketClient.send(p);
        } catch (Exception e) {
          if (socketServer.isClosed()) return;
        }
      }
    });

    Thread s2c = new Thread(() -> {
      byte[] buf = new byte[MAX_PACKET_SIZE];
      DatagramPacket p = new DatagramPacket(buf, buf.length);
      while (true) {
        try {
          p.setLength(buf.length);
          socketClient.receive(p);
          if (clientAddress == null) continue;
          p.setAddress(clientAddress);
          p.setPort(clientPort);
          if (simulateWAN(lossS2C)) socketServer.send(p);
        } catch (Exception e) {
          if (socketClient.isClosed()) return;
        }
      }
    });
    c2s.start();
    s2c.start();
  }
}
