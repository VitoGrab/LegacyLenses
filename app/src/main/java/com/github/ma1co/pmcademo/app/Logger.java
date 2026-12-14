package com.github.ma1co.pmcademo.app;

import android.os.Environment;

import java.io.*;

public class Logger {
    /** Set true for diagnostic builds. Normal releases keep only IMAGE/WARN/ERROR. */
    private static final boolean WRITE_DEBUG = false;
    private static final boolean WRITE_INFO = true;

    public static File getFile() {
        return new File(Environment.getExternalStorageDirectory(), "LLEGACY/LOG.TXT");
    }

    protected static void log(String msg) {
        try {
            getFile().getParentFile().mkdirs();
            BufferedWriter writer = new BufferedWriter(new FileWriter(getFile(), true));
            writer.append(msg);
            writer.newLine();
            writer.close();
        } catch (IOException e) {}
    }
    protected static void log(String type, String msg) { log("[" + type + "] " + msg); }

    public static void debug(String msg) { if (WRITE_DEBUG) log("DEBUG", msg); }
    public static void info(String msg) { if (WRITE_INFO) log("INFO", msg); }
    public static void warn(String msg) { log("WARN", msg); }
    public static void error(String msg) { log("ERROR", msg); }

    /** Image register is separate from diagnostic LOG.TXT. */
    public static synchronized void capture(String lastPhoto, String timestamp,
                                            String mode, String driveMode,
                                            String lensType, String lensModel,
                                            String focalLength, String fNumber,
                                            String accessories) {
        File file = new File(Environment.getExternalStorageDirectory(),
                "LLEGACY/LLENSES.CSV");
        try {
            file.getParentFile().mkdirs();
            boolean needsHeader = !file.exists() || file.length() == 0;
            BufferedWriter writer = new BufferedWriter(new OutputStreamWriter(
                    new FileOutputStream(file, true), "UTF-8"));
            try {
                if (needsHeader) {
                    writer.write("LastPhoto;Timestamp;Mode;DriveMode;LensType;LensModel;FocalLength;FNumber;Accessories");
                    writer.newLine();
                }
                String[] values = { lastPhoto, timestamp, mode, driveMode, lensType,
                                    lensModel, focalLength, fNumber, accessories };
                for (int i = 0; i < values.length; i++) {
                    if (i > 0) writer.write(';');
                    writer.write(csvField(values[i]));
                }
                writer.newLine();
            } finally {
                writer.close();
            }
        } catch (IOException e) {
            error("Cannot append LLENSES.CSV: " + e.toString());
        }
    }

    private static String csvField(String value) {
        if (value == null) return "";
        // Keep one physical line per capture.
        String s = value.replace('\r', ' ').replace('\n', ' ');
        if (s.indexOf(';') >= 0 || s.indexOf('"') >= 0) {
            return "\"" + s.replace("\"", "\"\"") + "\"";
        }
        return s;
    }
}
