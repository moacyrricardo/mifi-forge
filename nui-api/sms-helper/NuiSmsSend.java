// nui-sms send helper. Runs on the MF800 as the radio user (uid 1001):
//   su 1001 app_process /system/bin NuiSmsSend <dest> <b64text|-> <reqId> [--dry-run]
// With "-" the base64 text is read from stdin, so the message never appears in ps / /proc/<pid>/cmdline.
// Pure reflection against the Android framework so it compiles with only the JDK (no android.jar).
// It calls the isms service directly instead of SmsManager: SmsManager sends the caller's package name,
// which is null under app_process, and AppOps then refuses SEND_SMS. Sending as radio and naming its
// package (com.android.phone, override with NUI_SMS_PKG) passes both the AppOps check and SMSDispatcher's
// "calling app must have a package" check.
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
    String enc = args.get(1);
    if ("-".equals(enc)) {
      java.io.ByteArrayOutputStream in = new java.io.ByteArrayOutputStream();
      byte[] buf = new byte[4096]; int n;
      while ((n = System.in.read(buf)) > 0) in.write(buf, 0, n);
      enc = new String(in.toByteArray(), "US-ASCII").trim();
    }
    byte[] raw = (byte[]) b64.getMethod("decode", String.class, int.class).invoke(null, enc, 0);
    String text = new String(raw, "UTF-8");

    // Some framework paths want a Looper on the thread; best-effort, ignore if unavailable.
    try { Class<?> lp = Class.forName("android.os.Looper"); lp.getMethod("prepare").invoke(null); } catch (Throwable ignore) {}

    Class<?> smC = Class.forName("android.telephony.SmsManager");
    Object sm = smC.getMethod("getDefault").invoke(null);
    @SuppressWarnings("unchecked")
    ArrayList<String> parts = (ArrayList<String>) smC.getMethod("divideMessage", String.class).invoke(sm, text);

    String pkg = System.getenv("NUI_SMS_PKG"); if (pkg == null || pkg.length() == 0) pkg = "com.android.phone";
    Object binder = Class.forName("android.os.ServiceManager").getMethod("getService", String.class).invoke(null, "isms");
    if (binder == null) { System.out.println("ERR isms service not found"); return; }
    Object isms = Class.forName("com.android.internal.telephony.ISms$Stub")
        .getMethod("asInterface", Class.forName("android.os.IBinder")).invoke(null, binder);
    // Android 4.4: sendMultipartText(String callingPkg, String dest, String scAddr, List parts, List sentIntents, List deliveryIntents)
    Method send = null;
    for (Method m : isms.getClass().getMethods()) {
      Class<?>[] p = m.getParameterTypes();
      if (m.getName().equals("sendMultipartText") && p.length == 6 && p[0] == String.class) { send = m; break; }
    }
    if (send == null) { System.out.println("ERR isms.sendMultipartText(callingPkg, ...) not found"); return; }

    if (dry) { System.out.println("DRYRUN ok dest=" + dest + " parts=" + parts.size() + " chars=" + text.length() + " pkg=" + pkg + " req=" + reqId); return; }

    send.invoke(isms, pkg, dest, null, parts, null, null);
    // Accepted by the SMS service. The network result arrives later; 3404 reads it back from mmssms.db.
    System.out.println("SENT parts=" + parts.size() + " req=" + reqId);
  }
}
