/**
 * Berechnung des Retransmission-Timeouts (RTO) wie bei TCP (SRTT/RTTVAR). Zeiten in ms.
 *
 * Fuer Experiment 8.7: Ist die Umgebungsvariable FIXED_RTO gesetzt (z.B. FIXED_RTO=1000),
 * wird ein starres Timeout mit diesem Wert verwendet (keine Anpassung, keine Verdopplung).
 * Ohne FIXED_RTO verhaelt sich die Klasse genau wie vorher.
 */
public class TimeoutCalculation {
    private static final int FIXED = readFixed();

    private long startTime;
    private int rto = 1000;                 // Startwert 1 s
    private double srtt = -1, rttvar = 0;

    public TimeoutCalculation() {
        setStartTime();
        if (FIXED > 0) rto = FIXED;
    }

    private static int readFixed() {
        try {
            return Integer.parseInt(System.getenv().getOrDefault("FIXED_RTO", "0"));
        } catch (NumberFormatException e) {
            return 0;
        }
    }

    /** Timer starten */
    public void setStartTime() { startTime = System.nanoTime() / 1_000_000; }

    /** @return true, wenn der Timeout abgelaufen ist (now in ms, nanoTime-Basis) */
    public boolean checkRto(long now) { return now - startTime >= rto; }

    /** Neue RTT-Messung (nur für nicht wiederholte Pakete) */
    public void updateRto(int rtt) { if (FIXED == 0) calculateRto(rtt); }

    /** Timeout ist aufgetreten: RTO verdoppeln (max. 2 s) */
    public void updateRto() { if (FIXED == 0) rto = Math.min(2000, rto * 2); }

    private void calculateRto(long rtt) {
        if (srtt < 0) { srtt = rtt; rttvar = rtt / 2.0; }
        else { rttvar = 0.75 * rttvar + 0.25 * Math.abs(srtt - rtt); srtt = 0.875 * srtt + 0.125 * rtt; }
        rto = (int) Math.max(100, Math.min(2000, srtt + 4 * rttvar));
    }

    public long getStartTime() { return startTime; }
    public int getRto() { return rto; }
}
