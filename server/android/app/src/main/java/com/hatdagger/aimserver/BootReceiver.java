package com.hatdagger.aimserver;

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;

/** Starts the server when the phone turns on (if chosen), and after an app update if it was running. */
public class BootReceiver extends BroadcastReceiver {
    @Override
    public void onReceive(Context c, Intent intent) {
        SharedPreferences p = c.getSharedPreferences("prefs", Context.MODE_PRIVATE);
        String a = intent.getAction();
        boolean boot = Intent.ACTION_BOOT_COMPLETED.equals(a) && p.getBoolean("boot", true);
        boolean update = Intent.ACTION_MY_PACKAGE_REPLACED.equals(a) && p.getBoolean("running", false);
        if (boot || update) {
            try {
                ServerService.start(c);
            } catch (Exception e) {
                ServerService.note("Couldn't start at boot: " + e);
            }
        }
    }
}
