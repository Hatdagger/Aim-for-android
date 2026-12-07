package com.hatdagger.aimserver;

import android.Manifest;
import android.app.Activity;
import android.app.AlertDialog;
import android.content.DialogInterface;
import android.content.Intent;
import android.content.SharedPreferences;
import android.content.pm.PackageManager;
import android.graphics.Color;
import android.graphics.Typeface;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.os.PowerManager;
import android.provider.Settings;
import android.util.TypedValue;
import android.view.View;
import android.view.ViewGroup;
import android.widget.Button;
import android.widget.CheckBox;
import android.widget.CompoundButton;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;
import android.widget.Toast;

import org.json.JSONArray;
import org.json.JSONObject;

import java.io.File;
import java.io.FileOutputStream;
import java.io.InputStream;
import java.text.SimpleDateFormat;
import java.util.Arrays;
import java.util.Date;
import java.util.HashSet;
import java.util.Locale;
import java.util.Set;
import java.util.zip.ZipEntry;
import java.util.zip.ZipInputStream;

/** Start/stop, status, log, and setup for running the AIM server on this phone. */
public class MainActivity extends Activity {
    private static final int PICK_ZIP = 7;
    /** The files moved over from a laptop's "AIM Server Data" folder. */
    private static final Set<String> IMPORT_FILES = new HashSet<>(Arrays.asList(
            "settings.json", "state.json", "oscar.sqlite", "oscar.sqlite-wal", "oscar.sqlite-shm",
            "tls-cert.pem", "tls-key.pem"));

    private final Handler main = new Handler(Looper.getMainLooper());
    private TextView state, details, warnings, log;
    private Button toggle, panel, battery;
    private ScrollView scroll;
    private volatile boolean visible;
    private volatile boolean busy;

    @Override
    protected void onCreate(Bundle b) {
        super.onCreate(b);
        scroll = new ScrollView(this);
        LinearLayout col = new LinearLayout(this);
        col.setOrientation(LinearLayout.VERTICAL);
        int pad = dp(16);
        col.setPadding(pad, pad, pad, pad);
        scroll.addView(col);

        state = text(col, 26, Typeface.BOLD);
        details = text(col, 15, Typeface.NORMAL);
        warnings = text(col, 14, Typeface.NORMAL);
        warnings.setTextColor(Color.rgb(0xB0, 0x30, 0x20));

        toggle = button(col, "Start server");
        toggle.setOnClickListener(new View.OnClickListener() {
            public void onClick(View v) { toggle(); }
        });
        panel = button(col, "Open control panel (accounts, invites, settings)");
        panel.setOnClickListener(new View.OnClickListener() {
            public void onClick(View v) { startActivity(new Intent(MainActivity.this, PanelActivity.class)); }
        });

        final SharedPreferences prefs = getSharedPreferences("prefs", MODE_PRIVATE);
        CheckBox boot = new CheckBox(this);
        boot.setText("Start the server when the phone turns on");
        boot.setChecked(prefs.getBoolean("boot", true));
        boot.setOnCheckedChangeListener(new CompoundButton.OnCheckedChangeListener() {
            public void onCheckedChanged(CompoundButton bt, boolean on) {
                prefs.edit().putBoolean("boot", on).apply();
            }
        });
        col.addView(boot);

        battery = button(col, "Let it run in the background (turn off battery saving for this app)");
        battery.setOnClickListener(new View.OnClickListener() {
            public void onClick(View v) { askBattery(); }
        });

        Button imp = button(col, "Move my server from the laptop…");
        imp.setOnClickListener(new View.OnClickListener() {
            public void onClick(View v) { explainImport(); }
        });

        TextView tip = text(col, 13, Typeface.ITALIC);
        tip.setText("Keep the phone plugged in and on your home Wi-Fi. Only run the server on one device "
                + "at a time: stop it on the laptop first.");

        TextView logTitle = text(col, 16, Typeface.BOLD);
        logTitle.setText("Log");
        log = text(col, 11, Typeface.NORMAL);
        log.setTypeface(Typeface.MONOSPACE);
        log.setTextIsSelectable(true);

        setContentView(scroll);

        if (Build.VERSION.SDK_INT >= 33
                && checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) {
            requestPermissions(new String[]{Manifest.permission.POST_NOTIFICATIONS}, 1);
        }
    }

    @Override
    protected void onResume() {
        super.onResume();
        visible = true;
        battery.setVisibility(needsBatteryExemption() ? View.VISIBLE : View.GONE);
        poll();
    }

    @Override
    protected void onPause() {
        visible = false;
        super.onPause();
    }

    private void poll() {
        new Thread(new Runnable() {
            public void run() {
                JSONObject st = null;
                try {
                    if (Panel.alive(MainActivity.this)) st = Panel.status(MainActivity.this);
                } catch (Exception ignored) {
                }
                final JSONObject s = st;
                main.post(new Runnable() {
                    public void run() {
                        show(s);
                        if (visible) main.postDelayed(new Runnable() {
                            public void run() { if (visible) poll(); }
                        }, 2000);
                    }
                });
            }
        }).start();
    }

    private void show(JSONObject s) {
        String phase = ServerService.phase;
        boolean on = !"stopped".equals(phase);
        if (busy) {
            state.setText("Importing…");
        } else if (s != null && "running".equals(s.optString("state"))) {
            state.setText("Running");
        } else if ("stopping".equals(phase)) {
            state.setText("Stopping…");
        } else if ("restarting".equals(phase)) {
            state.setText("Restarting…");
        } else if (on) {
            state.setText("Starting…");
        } else {
            state.setText("Stopped");
        }
        state.setTextColor(s != null && "running".equals(s.optString("state")) ? Color.rgb(0x1E, 0x7D, 0x32) : Color.DKGRAY);
        toggle.setText(on ? "Stop server" : "Start server");
        toggle.setEnabled(!busy && !"stopping".equals(phase));
        panel.setEnabled(s != null);

        StringBuilder d = new StringBuilder();
        StringBuilder w = new StringBuilder();
        if (s != null) {
            line(d, "Home Wi-Fi address", s.optString("lan_address"));
            String pub = s.optString("hostname");
            if (pub.isEmpty()) pub = s.optString("public_address");
            line(d, "Internet address", pub);
            int online = s.optInt("online", -1);
            if (online >= 0) line(d, "Signed on now", String.valueOf(online));
            line(d, "Accounts", String.valueOf(s.optInt("accounts")));
            if (s.optInt("review") > 0) line(d, "Need review", String.valueOf(s.optInt("review")));
            String err = s.optString("error");
            if (!err.isEmpty() && !"null".equals(err)) w.append(err).append("\n\n");
            JSONArray ws = s.optJSONArray("warnings");
            for (int i = 0; ws != null && i < ws.length(); i++) {
                w.append(ws.optString(i).replace("this computer", "this phone")).append("\n\n");
            }
        }
        details.setText(d.toString().trim());
        details.setVisibility(d.length() == 0 ? View.GONE : View.VISIBLE);
        warnings.setText(w.toString().trim());
        warnings.setVisibility(w.length() == 0 ? View.GONE : View.VISIBLE);

        boolean atBottom = scroll.getScrollY() + scroll.getHeight() >= scroll.getChildAt(0).getHeight() - dp(40);
        log.setText(ServerService.logText(150));
        if (atBottom && log.length() > 0) scroll.post(new Runnable() {
            public void run() { scroll.fullScroll(View.FOCUS_DOWN); }
        });
    }

    private static void line(StringBuilder sb, String k, String v) {
        if (v == null || v.isEmpty() || "null".equals(v)) return;
        sb.append(k).append(": ").append(v).append('\n');
    }

    private void toggle() {
        if ("stopped".equals(ServerService.phase)) ServerService.start(this);
        else ServerService.stop(this);
        main.postDelayed(new Runnable() { public void run() { show(null); } }, 100);
    }

    private boolean needsBatteryExemption() {
        if (Build.VERSION.SDK_INT < 23) return false;
        PowerManager pm = (PowerManager) getSystemService(POWER_SERVICE);
        return pm != null && !pm.isIgnoringBatteryOptimizations(getPackageName());
    }

    private void askBattery() {
        if (Build.VERSION.SDK_INT < 23) return;
        try {
            startActivity(new Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS,
                    Uri.parse("package:" + getPackageName())));
        } catch (Exception e) {
            try {
                startActivity(new Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS));
            } catch (Exception ignored) {
                Toast.makeText(this, "Open Settings → Battery and allow AIM Server to run in the background.",
                        Toast.LENGTH_LONG).show();
            }
        }
    }

    // ---- Moving the server over from the laptop ----

    private void explainImport() {
        new AlertDialog.Builder(this)
                .setTitle("Move my server from the laptop")
                .setMessage("This brings over your accounts, buddy lists, invites, settings and the server's "
                        + "security certificate, so people's AIM apps keep working.\n\n"
                        + "1. On the laptop, stop the server and quit AIM Server.\n"
                        + "2. Zip the \"AIM Server Data\" folder (next to aim-server). On Windows: right-click it → "
                        + "Send to → Compressed (zipped) folder.\n"
                        + "3. Copy the zip to this phone (USB, Drive, email to yourself…).\n"
                        + "4. Tap Choose zip below and pick it.\n\n"
                        + "This replaces the accounts and settings on this phone. The old ones are kept in a backup "
                        + "folder inside the app.")
                .setPositiveButton("Choose zip", new DialogInterface.OnClickListener() {
                    public void onClick(DialogInterface d, int w) { pickZip(); }
                })
                .setNegativeButton("Cancel", null)
                .show();
    }

    private void pickZip() {
        Intent i = new Intent(Intent.ACTION_GET_CONTENT);
        i.setType("*/*");
        i.addCategory(Intent.CATEGORY_OPENABLE);
        try {
            startActivityForResult(Intent.createChooser(i, "Choose the AIM Server Data zip"), PICK_ZIP);
        } catch (Exception e) {
            Toast.makeText(this, "No file picker on this phone.", Toast.LENGTH_LONG).show();
        }
    }

    @Override
    protected void onActivityResult(int req, int res, Intent data) {
        super.onActivityResult(req, res, data);
        if (req != PICK_ZIP || res != RESULT_OK || data == null || data.getData() == null) return;
        final Uri uri = data.getData();
        busy = true;
        new Thread(new Runnable() {
            public void run() { importZip(uri); }
        }).start();
    }

    private void importZip(Uri uri) {
        String result;
        boolean wasRunning = !"stopped".equals(ServerService.phase);
        try {
            File dir = Panel.dataDir(this);
            File tmp = new File(getCacheDir(), "import");
            deleteTree(tmp);
            tmp.mkdirs();
            int found = 0;
            InputStream in = getContentResolver().openInputStream(uri);
            if (in == null) throw new Exception("couldn't open the file");
            ZipInputStream z = new ZipInputStream(in);
            try {
                ZipEntry e;
                while ((e = z.getNextEntry()) != null) {
                    if (e.isDirectory()) continue;
                    String name = e.getName().replace('\\', '/');
                    name = name.substring(name.lastIndexOf('/') + 1);
                    if (!IMPORT_FILES.contains(name)) continue;
                    FileOutputStream out = new FileOutputStream(new File(tmp, name));
                    byte[] buf = new byte[65536];
                    int n;
                    while ((n = z.read(buf)) > 0) out.write(buf, 0, n);
                    out.close();
                    found++;
                }
            } finally {
                z.close();
            }
            if (!new File(tmp, "oscar.sqlite").exists() && !new File(tmp, "settings.json").exists()) {
                throw new Exception("that zip doesn't look like an \"AIM Server Data\" folder "
                        + "(no oscar.sqlite or settings.json inside)");
            }
            if (wasRunning) {
                ServerService.stop(this);
                for (int i = 0; i < 60 && !"stopped".equals(ServerService.phase); i++) Thread.sleep(250);
            }
            // Keep what was on the phone, then put the laptop's files in place.
            File backup = new File(dir, "backup-" + new SimpleDateFormat("yyyyMMdd-HHmmss", Locale.US).format(new Date()));
            backup.mkdirs();
            for (String name : IMPORT_FILES) {
                File f = new File(dir, name);
                if (f.exists()) f.renameTo(new File(backup, name));
            }
            new File(dir, "settings.env").delete();
            File[] got = tmp.listFiles();
            for (File f : got == null ? new File[0] : got) {
                if (!f.renameTo(new File(dir, f.getName()))) throw new Exception("couldn't move " + f.getName());
            }
            deleteTree(tmp);
            ServerService.note("Imported " + found + " files from the laptop. The phone's old files are in "
                    + backup.getName() + ".");
            result = "Imported your server from the laptop.";
        } catch (Exception e) {
            ServerService.note("Import failed: " + e.getMessage());
            result = "Import failed: " + e.getMessage();
        }
        if (wasRunning) ServerService.start(this);
        busy = false;
        final String msg = result;
        main.post(new Runnable() {
            public void run() { Toast.makeText(MainActivity.this, msg, Toast.LENGTH_LONG).show(); }
        });
    }

    private static void deleteTree(File f) {
        File[] kids = f.listFiles();
        if (kids != null) for (File k : kids) deleteTree(k);
        f.delete();
    }

    // ---- Small layout helpers ----

    private TextView text(LinearLayout col, int sp, int style) {
        TextView t = new TextView(this);
        t.setTextSize(TypedValue.COMPLEX_UNIT_SP, sp);
        t.setTypeface(Typeface.DEFAULT, style);
        t.setPadding(0, dp(6), 0, dp(6));
        col.addView(t, new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT));
        return t;
    }

    private Button button(LinearLayout col, String label) {
        Button b = new Button(this);
        b.setText(label);
        b.setAllCaps(false);
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT);
        lp.topMargin = dp(6);
        col.addView(b, lp);
        return b;
    }

    private int dp(int v) {
        return (int) (v * getResources().getDisplayMetrics().density + 0.5f);
    }
}
