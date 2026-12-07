package com.hatdagger.aimserver;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.app.Service;
import android.content.Context;
import android.content.Intent;
import android.net.wifi.WifiManager;
import android.os.Build;
import android.os.Handler;
import android.os.IBinder;
import android.os.Looper;
import android.os.PowerManager;

import java.io.BufferedReader;
import java.io.File;
import java.io.InputStreamReader;
import java.text.SimpleDateFormat;
import java.util.ArrayList;
import java.util.Date;
import java.util.List;
import java.util.Locale;

/**
 * Keeps the AIM Server program (and, through it, Open OSCAR Server) running in
 * the background as a foreground service, with the phone's CPU and Wi-Fi kept
 * awake while it runs. Restarts the program if it ever stops by itself.
 */
public class ServerService extends Service {
    static final String ACTION_START = "com.hatdagger.aimserver.START";
    static final String ACTION_STOP = "com.hatdagger.aimserver.STOP";
    static final String CHANNEL = "server";
    static final int NOTIF_ID = 1;

    /** What the service is doing: stopped, starting, running, stopping, restarting. */
    static volatile String phase = "stopped";

    private static final List<String> LOG = new ArrayList<>();
    private static final int LOG_MAX = 400;

    static void log(String line) {
        synchronized (LOG) {
            LOG.add(line);
            while (LOG.size() > LOG_MAX) LOG.remove(0);
        }
    }

    static void note(String msg) {
        log(new SimpleDateFormat("HH:mm:ss", Locale.US).format(new Date()) + " [phone] " + msg);
    }

    static String logText(int lastLines) {
        StringBuilder sb = new StringBuilder();
        synchronized (LOG) {
            for (int i = Math.max(0, LOG.size() - lastLines); i < LOG.size(); i++) {
                sb.append(LOG.get(i)).append('\n');
            }
        }
        return sb.toString();
    }

    static void start(Context c) {
        c.getSharedPreferences("prefs", MODE_PRIVATE).edit().putBoolean("running", true).apply();
        Intent i = new Intent(c, ServerService.class).setAction(ACTION_START);
        if (Build.VERSION.SDK_INT >= 26) c.startForegroundService(i);
        else c.startService(i);
    }

    static void stop(Context c) {
        c.getSharedPreferences("prefs", MODE_PRIVATE).edit().putBoolean("running", false).apply();
        c.startService(new Intent(c, ServerService.class).setAction(ACTION_STOP));
    }

    private final Handler main = new Handler(Looper.getMainLooper());
    private volatile Process proc;
    private volatile boolean stopWanted;
    private int quickFails;
    private PowerManager.WakeLock wake;
    private WifiManager.WifiLock wifi;
    private WifiManager.MulticastLock multicast;

    @Override
    public IBinder onBind(Intent intent) {
        return null;
    }

    @Override
    public int onStartCommand(Intent intent, int flags, int startId) {
        String action = intent == null ? ACTION_START : intent.getAction();
        if (ACTION_STOP.equals(action)) {
            getSharedPreferences("prefs", MODE_PRIVATE).edit().putBoolean("running", false).apply();
            if (proc == null && !"restarting".equals(phase)) {
                phase = "stopped";
                stopSelf();
                return START_NOT_STICKY;
            }
            stopWanted = true;
            main.removeCallbacksAndMessages(null);
            phase = "stopping";
            note("Stopping the server…");
            new Thread(new Runnable() {
                public void run() { shutDown(); }
            }).start();
            return START_NOT_STICKY;
        }
        startForeground(NOTIF_ID, notification("Starting…"));
        acquireLocks();
        if (proc == null && !"starting".equals(phase) && !"restarting".equals(phase)) {
            stopWanted = false;
            quickFails = 0;
            launch();
        }
        return START_STICKY;
    }

    private void launch() {
        phase = "starting";
        new Thread(new Runnable() {
            public void run() { runServer(); }
        }, "aim-server").start();
    }

    private void runServer() {
        Context c = this;
        File dir = Panel.dataDir(c);
        String libDir = getApplicationInfo().nativeLibraryDir;
        File server = new File(libDir, "libaimserver.so");
        File oscar = new File(libDir, "liboscar.so");
        if (!server.exists() || !oscar.exists()) {
            note("This build of the app doesn't include the server for this phone's processor ("
                    + Build.SUPPORTED_ABIS[0] + ").");
            phase = "stopped";
            main.post(new Runnable() { public void run() { finish(); } });
            return;
        }
        // A server left over from before (say the app was force-closed) still
        // holds the ports: ask it to quit first so this one can take over.
        if (Panel.alive(c)) {
            note("Found a server still running from before; restarting it.");
            Panel.quit(c);
            for (int i = 0; i < 40 && Panel.alive(c); i++) sleep(250);
        }
        if (stopWanted) return;
        long started = System.currentTimeMillis();
        try {
            ProcessBuilder pb = new ProcessBuilder(server.getAbsolutePath(),
                    "-data", dir.getAbsolutePath(),
                    "-oscar", oscar.getAbsolutePath(),
                    "-no-browser", "-start");
            pb.directory(dir);
            pb.redirectErrorStream(true);
            pb.environment().put("AIM_SERVER_LOG_STDOUT", "1");
            pb.environment().put("HOME", dir.getAbsolutePath());
            pb.environment().put("TMPDIR", getCacheDir().getAbsolutePath());
            Process p = pb.start();
            proc = p;
            phase = "running";
            updateNotification("Running. Tap to open.");
            BufferedReader r = new BufferedReader(new InputStreamReader(p.getInputStream(), "UTF-8"));
            String line;
            while ((line = r.readLine()) != null) log(line);
            int code = p.waitFor();
            proc = null;
            if (!stopWanted) note("The server stopped by itself (exit code " + code + ").");
        } catch (Exception e) {
            proc = null;
            note("Couldn't run the server: " + e);
        }
        if (stopWanted) return;
        // Restart, waiting longer each time it fails right away.
        if (System.currentTimeMillis() - started < 60000) quickFails++;
        else quickFails = 0;
        long delay = Math.min(300000L, 5000L << Math.min(quickFails, 6));
        phase = "restarting";
        note("Restarting in " + (delay / 1000) + " s.");
        updateNotification("Restarting…");
        main.postDelayed(new Runnable() {
            public void run() {
                if (!stopWanted) launch();
            }
        }, delay);
    }

    private void shutDown() {
        Process p = proc;
        if (p != null) {
            Panel.quit(this); // clean stop: Open OSCAR Server closes its database
            for (int i = 0; i < 40 && proc != null; i++) sleep(250);
            p = proc;
            if (p != null) {
                note("The server didn't stop in time; closing it.");
                p.destroy();
            }
        }
        phase = "stopped";
        note("Server stopped.");
        main.post(new Runnable() { public void run() { finish(); } });
    }

    private void finish() {
        releaseLocks();
        if (Build.VERSION.SDK_INT >= 24) stopForeground(STOP_FOREGROUND_REMOVE);
        else stopForeground(true);
        stopSelf();
    }

    @Override
    public void onDestroy() {
        main.removeCallbacksAndMessages(null);
        Process p = proc;
        if (p != null) {
            stopWanted = true;
            p.destroy();
        }
        releaseLocks();
        super.onDestroy();
    }

    private void acquireLocks() {
        try {
            if (wake == null) {
                PowerManager pm = (PowerManager) getSystemService(POWER_SERVICE);
                wake = pm.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "AIMServer:server");
                wake.setReferenceCounted(false);
                wake.acquire();
            }
            WifiManager wm = (WifiManager) getApplicationContext().getSystemService(WIFI_SERVICE);
            if (wifi == null && wm != null) {
                @SuppressWarnings("deprecation")
                int mode = WifiManager.WIFI_MODE_FULL_HIGH_PERF;
                wifi = wm.createWifiLock(mode, "AIMServer:wifi");
                wifi.setReferenceCounted(false);
                wifi.acquire();
            }
            if (multicast == null && wm != null) { // lets the router's UPnP replies through
                multicast = wm.createMulticastLock("AIMServer:upnp");
                multicast.setReferenceCounted(false);
                multicast.acquire();
            }
        } catch (Exception e) {
            note("Couldn't keep the phone awake: " + e);
        }
    }

    private void releaseLocks() {
        try {
            if (wake != null) wake.release();
            if (wifi != null) wifi.release();
            if (multicast != null) multicast.release();
        } catch (Exception ignored) {
        }
        wake = null;
        wifi = null;
        multicast = null;
    }

    private void updateNotification(final String text) {
        main.post(new Runnable() {
            public void run() {
                NotificationManager nm = (NotificationManager) getSystemService(NOTIFICATION_SERVICE);
                if (nm != null && !"stopped".equals(phase)) nm.notify(NOTIF_ID, notification(text));
            }
        });
    }

    private Notification notification(String text) {
        NotificationManager nm = (NotificationManager) getSystemService(NOTIFICATION_SERVICE);
        Notification.Builder b;
        if (Build.VERSION.SDK_INT >= 26) {
            if (nm.getNotificationChannel(CHANNEL) == null) {
                NotificationChannel ch = new NotificationChannel(CHANNEL, "AIM server running",
                        NotificationManager.IMPORTANCE_LOW);
                ch.setShowBadge(false);
                nm.createNotificationChannel(ch);
            }
            b = new Notification.Builder(this, CHANNEL);
        } else {
            b = new Notification.Builder(this);
        }
        int piFlags = Build.VERSION.SDK_INT >= 23 ? PendingIntent.FLAG_IMMUTABLE : 0;
        PendingIntent open = PendingIntent.getActivity(this, 0,
                new Intent(this, MainActivity.class), piFlags | PendingIntent.FLAG_UPDATE_CURRENT);
        PendingIntent stop = PendingIntent.getService(this, 1,
                new Intent(this, ServerService.class).setAction(ACTION_STOP), piFlags);
        b.setSmallIcon(R.drawable.ic_stat_server)
                .setContentTitle("AIM Server")
                .setContentText(text)
                .setContentIntent(open)
                .setOngoing(true)
                .addAction(0, "Stop", stop);
        if (Build.VERSION.SDK_INT >= 31) {
            b.setForegroundServiceBehavior(Notification.FOREGROUND_SERVICE_IMMEDIATE);
        }
        return b.build();
    }

    private static void sleep(long ms) {
        try {
            Thread.sleep(ms);
        } catch (InterruptedException ignored) {
        }
    }
}
