import java.io.IOException;
import java.util.logging.Level;
import java.util.logging.Logger;
import utils.CustomLoggingHandler;
import utils.Socket;

/** @author Jörg Vogt */

/*
 * Remarks: UDP-checksum calculation, UDP-Lite RFC 3828
 * UDP checksum is calculated over IP-Pseudo-Header, UDP-Header, UDP-Data
 * No option to disable checksum in JAVA for UDP
 * UDP-Lite is part of Linux-kernel since 2.6.20
 * UDP-Lite support in java not clear
 */

public class FileCopy {
  static int port;
  static int delay;
  static double loss;
  static String dir = "";      // directory for files
  protected static Logger logger;

  public static void main(String[] args) throws IOException {
    if (args.length < 1) {
      printUsageAndExit();
    }

    logger = Logger.getLogger(Logger.GLOBAL_LOGGER_NAME);
    CustomLoggingHandler.prepareLogger(logger, args[0].equals("client"));

    /*
     * Set logging level:
     * SEVERE, WARNING, INFO, CONFIG, FINE, FINER, FINEST
     *
     * Level.CONFIG: default information
     * Level.ALL: debugging information
     */
    logger.setLevel(Level.ALL);

    if ((args.length != 2 || !args[0].equals("server"))
        && (args.length != 5 || !args[0].equals("client"))) {
      printUsageAndExit();
    }

    switch (args[0]) {
      case "client":
        String host = args[1];
        port = Integer.parseInt(args[2]);
        String fileName = args[3];
        byte arqProt = (byte) Integer.parseInt(args[4]);

        System.out.println("Client started for connection to: " + host + " at port " + port);
        System.out.println("Protokoll: " + arqProt);

        sendFile(host, port, fileName, arqProt);
        break;

      case "server":
        port = Integer.parseInt(args[1]);

        System.out.println("Server started at port: " + port);
        logger.log(Level.INFO, "Server started at port: " + port);

        handleConnection(port);
        break;

      default:
        printUsageAndExit();
    }
  }

  private static void printUsageAndExit() {
    System.out.println("Usage: FileCopy server port");
    System.out.println("Usage: FileCopy client host port file gbn-window-size");
    System.out.println();
    System.out.println("Network loss and delay are configured externally via ChannelProxy.");
    System.out.println("Example:");
    System.out.println("  java utils.ChannelProxy 3340 0.1 100 localhost 3400");
    System.exit(1);
  }

  private static void sendFile(String host, int port, String fileName, byte arq)
      throws IOException {
    // establish socket - exception possible
    // TODO Exception handling
    Socket socket = new Socket(host, port);
    FileTransfer myFT = new FileTransfer(host, socket, fileName, arq);

    boolean c = myFT.file_req();

    if (c) {
      System.out.println("Client-AW: Ready");
      System.exit(0);
    } else {
      System.out.println("Client-AW: Abort because of maximum retransmission");
      System.exit(1);
    }
  }

  private static void handleConnection(int port) throws IOException {
    // establish connection
    Socket socket = new Socket(port);
    FileTransfer myFT = new FileTransfer(socket, dir);

    do {
      if (myFT.file_init()) {
        logger.log(Level.INFO, "file received correctly");
      } else {
        logger.log(Level.WARNING, "file receive abort (time out or CRC error)");
      }
    } while (true);
  }
}