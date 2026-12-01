// nui-sms send helper. Runs on the MF800 via: app_process /system/bin NuiSmsSend <dest> <b64text> <reqId> [--dry-run]
// Pure reflection against the Android framework so it compiles with only the JDK (no android.jar).
// Dexed by build.sh (dx --min-sdk-version=19); invoked by the nui-api sidecar funcNo 3404.
import java.lang.reflect.Method;
import java.util.ArrayList;
import java.util.List;

public class NuiSmsSend {
  public static void main(String[] a) throws Exception {
    boolean dry = false;
    List<String> args = new ArrayList<String>();
    for (int i = 0; i < a.length; i++) { if ("--dry-run".equals(a[i])) dry = true; else args.add(a[i]); }
    if (args.size() < 2) { System.out.println("ERR usage: <dest> <base64text> [reqId] [--dry-run]"); return; }
    String dest = args.get(0);
    String reqId = args.size() > 2 ? args.get(2) : "";

    // Base64 decode via android.util.Base64 (NO_WRAP=2, but DEFAULT=0 is fine for one line)
    Class<?> b64 = Class.forName("android.util.Base64");
    byte[] raw = (byte[]) b64.getMethod("decode", String.class, int.class).invoke(null, args.get(1), 0);
    String text = new String(raw, "UTF-8");

    // Some framework paths want a Looper on the thread; best-effort, ignore if unavailable.
    try { Class<?> lp = Class.forName("android.os.Looper"); lp.getMethod("prepare").invoke(null); } catch (Throwable ignore) {}

    Class<?> smC = Class.forName("android.telephony.SmsManager");
    Object sm = smC.getMethod("getDefault").invoke(null);
    @SuppressWarnings("unchecked")
    ArrayList<String> parts = (ArrayList<String>) smC.getMethod("divideMessage", String.class).invoke(sm, text);

    if (dry) { System.out.println("DRYRUN ok dest=" + dest + " parts=" + parts.size() + " chars=" + text.length() + " req=" + reqId); return; }

    Method send = smC.getMethod("sendMultipartTextMessage", String.class, String.class, ArrayList.class, ArrayList.class, ArrayList.class);
    send.invoke(sm, dest, null, parts, null, null);
    System.out.println("SENT parts=" + parts.size() + " req=" + reqId);
  }
}
