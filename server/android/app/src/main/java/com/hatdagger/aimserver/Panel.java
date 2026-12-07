package com.hatdagger.aimserver;

import android.content.Context;

import org.json.JSONObject;

import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileInputStream;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.HttpURLConnection;
import java.net.URL;

/** Talks to the AIM Server's control panel on 127.0.0.1 (this phone only). */
final class Panel {
    private Panel() {}

    static File dataDir(Context c) {
        File d = new File(c.getFilesDir(), "AIM Server Data");
        d.mkdirs();
        return d;
    }

    static int port(Context c) {
        try {
            JSONObject s = new JSONObject(readFile(new File(dataDir(c), "settings.json")));
            int p = s.optInt("panel_port", 8190);
            return p > 0 ? p : 8190;
        } catch (Exception e) {
            return 8190;
        }
    }

    static String token(Context c) {
        try {
            return readFile(new File(dataDir(c), "panel-token")).trim();
        } catch (Exception e) {
            return "";
        }
    }

    static String url(Context c) {
        return "http://127.0.0.1:" + port(c) + "/?t=" + token(c);
    }

    /** True when an AIM Server answers on the panel port. */
    static boolean alive(Context c) {
        try {
            return "aim-server".equals(request(c, "GET", "/ping", 1500));
        } catch (Exception e) {
            return false;
        }
    }

    static JSONObject status(Context c) throws Exception {
        return new JSONObject(request(c, "GET", "/api/status", 3000));
    }

    /** Asks the running server to stop Open OSCAR Server and exit. */
    static void quit(Context c) {
        try {
            request(c, "POST", "/api/quit", 3000);
        } catch (Exception ignored) {
        }
    }

    static String request(Context c, String method, String path, int timeoutMs) throws Exception {
        HttpURLConnection h = (HttpURLConnection) new URL("http://127.0.0.1:" + port(c) + path).openConnection();
        try {
            h.setConnectTimeout(timeoutMs);
            h.setReadTimeout(timeoutMs);
            h.setRequestMethod(method);
            h.setUseCaches(false);
            h.setRequestProperty("Cookie", "aimpanel=" + token(c));
            h.setRequestProperty("X-AIM-Panel", "1");
            if ("POST".equals(method)) {
                h.setDoOutput(true);
                h.setRequestProperty("Content-Type", "application/json");
                OutputStream o = h.getOutputStream();
                o.write("{}".getBytes("UTF-8"));
                o.close();
            }
            int code = h.getResponseCode();
            InputStream in = code >= 400 ? h.getErrorStream() : h.getInputStream();
            String body = in == null ? "" : readAll(in);
            if (code >= 400) throw new Exception("HTTP " + code + ": " + body);
            return body;
        } finally {
            h.disconnect();
        }
    }

    static String readFile(File f) throws Exception {
        return readAll(new FileInputStream(f));
    }

    static String readAll(InputStream in) throws Exception {
        try {
            ByteArrayOutputStream out = new ByteArrayOutputStream();
            byte[] buf = new byte[8192];
            int n;
            while ((n = in.read(buf)) > 0) out.write(buf, 0, n);
            return out.toString("UTF-8");
        } finally {
            in.close();
        }
    }
}
