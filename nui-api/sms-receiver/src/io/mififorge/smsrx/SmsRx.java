package io.mififorge.smsrx;

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.provider.Telephony;
import android.telephony.SmsMessage;
import android.util.Base64;
import android.util.Log;
import java.io.File;
import java.io.FileOutputStream;

/**
 * Saves each incoming SMS as one line in files/inbox/<time>-<n>.msg:
 *   date_ms \t date_sent_ms \t base64(address) \t base64(body)
 * The root nui-api sidecar imports these files into the SMS provider (content://sms/inbox) and
 * deletes them. This app cannot write the inbox itself: on this data-only firmware Android 4.4 has
 * no default SMS app, and only the default SMS app may write it. Message text is never logged.
 */
public class SmsRx extends BroadcastReceiver {
  private static final String TAG = "nui-smsrx";
  private static int seq = 0;

  @Override
  public void onReceive(Context context, Intent intent) {
    if (!Telephony.Sms.Intents.SMS_RECEIVED_ACTION.equals(intent.getAction())) return; // e.g. the install wake-up
    SmsMessage[] parts = Telephony.Sms.Intents.getMessagesFromIntent(intent);
    if (parts == null || parts.length == 0) return;
    StringBuilder body = new StringBuilder();
    for (SmsMessage p : parts) { String s = p.getDisplayMessageBody(); if (s != null) body.append(s); }
    String addr = parts[0].getDisplayOriginatingAddress();
    long now = System.currentTimeMillis();
    String line = now + "\t" + parts[0].getTimestampMillis() + "\t"
        + b64(addr == null ? "" : addr) + "\t" + b64(body.toString()) + "\n";
    try {
      File dir = new File(context.getFilesDir(), "inbox");
      dir.mkdirs();
      String name = now + "-" + (seq++);
      File tmp = new File(dir, name + ".tmp");
      FileOutputStream out = new FileOutputStream(tmp);
      try { out.write(line.getBytes("UTF-8")); out.getFD().sync(); } finally { out.close(); }
      if (!tmp.renameTo(new File(dir, name + ".msg"))) throw new java.io.IOException("rename failed");
      Log.i(TAG, "saved sms parts=" + parts.length + " chars=" + body.length());
    } catch (Exception e) {
      Log.e(TAG, "could not save sms: " + e);
    }
  }

  private static String b64(String s) {
    try { return Base64.encodeToString(s.getBytes("UTF-8"), Base64.NO_WRAP); }
    catch (java.io.UnsupportedEncodingException e) { return ""; }
  }
}
