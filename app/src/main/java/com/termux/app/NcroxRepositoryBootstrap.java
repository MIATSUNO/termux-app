package com.termux.app;

import android.content.Context;
import android.content.SharedPreferences;
import android.util.Log;

import java.io.File;
import java.io.FileOutputStream;
import java.io.InputStream;
import java.util.Map;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.atomic.AtomicBoolean;

/** Runs only after TermuxInstaller reports successful bootstrap setup. */
final class NcroxRepositoryBootstrap {
    private static final String TAG = "NcroxBootstrap";
    private static final String PREFS = "ncrox_repo_bootstrap";
    private static final String DONE = "clone_complete";
    private static final String REPOSITORY = "https://github.com/N3CR0-X/ncrox.git";
    private static final ExecutorService EXECUTOR = Executors.newSingleThreadExecutor();
    private static final AtomicBoolean RUNNING = new AtomicBoolean(false);

    private NcroxRepositoryBootstrap() { }

    static void runOnceAfterBootstrap(Context context) {
        final Context app = context.getApplicationContext();
        final SharedPreferences preferences = app.getSharedPreferences(PREFS, Context.MODE_PRIVATE);
        if (preferences.getBoolean(DONE, false) || !RUNNING.compareAndSet(false, true)) return;
        EXECUTOR.execute(() -> {
            try {
                installGitAndClone(app, preferences);
            } catch (Exception e) {
                Log.e(TAG, "Bootstrap/clone failed; it will retry on a later app start", e);
            } finally {
                RUNNING.set(false);
            }
        });
    }

    private static void installGitAndClone(Context context, SharedPreferences preferences) throws Exception {
        File files = context.getFilesDir().getCanonicalFile();
        File prefix = new File(files, "usr").getCanonicalFile();
        File home = new File(files, "home").getCanonicalFile();
        if (!home.isDirectory() && !home.mkdirs()) throw new IllegalStateException("Cannot create private HOME");
        File git = new File(prefix, "bin/git");
        // This build's custom bootstrap is required to contain Git. Do not use apt here:
        // its sources are deliberately empty until an independently signed repo is operated.
        // The caller is reached only after setupBootstrapIfNeeded reports success.
        if (!git.isFile() || !git.canExecute())
            throw new IllegalStateException("Custom bootstrap is missing executable Git; refusing clone");

        File log = new File(files, "ncrox-bootstrap.log");

        File target = new File(home, "ncrox").getCanonicalFile();
        if (!target.getParentFile().equals(home)) throw new SecurityException("Clone path escaped HOME");
        if (target.exists()) {
            // Never overwrite or modify user data at the destination.
            preferences.edit().putBoolean(DONE, true).apply();
            Log.i(TAG, "Existing ~/ncrox preserved; clone skipped");
            return;
        }
        File stagingPath = new File(home, ".ncrox-clone.partial").getAbsoluteFile();
        File staging = stagingPath.getCanonicalFile();
        // Refuse symlinked staging paths; never clean up a user's pre-existing directory.
        if (!staging.equals(stagingPath) || !staging.getParentFile().equals(home))
            throw new SecurityException("Unsafe staging path; refusing to overwrite it");
        // A pre-existing partial path may belong to the user. Never delete it.
        if (staging.exists()) throw new IllegalStateException("Partial clone path already exists; preserving it");
        int clone = run(git, new String[]{"clone", "--depth=1", "--", REPOSITORY, staging.getAbsolutePath()}, prefix, home, log);
        if (clone != 0 || !new File(staging, ".git").isDirectory()) {
            deleteTreeWithin(staging, staging);
            throw new IllegalStateException("git clone failed (exit " + clone + ")");
        }
        if (target.exists() || !staging.renameTo(target)) {
            deleteTreeWithin(staging, staging);
            throw new IllegalStateException("Could not safely publish clone into ~/ncrox");
        }
        // Intentionally do not invoke, install, source, or execute anything from the repository.
        preferences.edit().putBoolean(DONE, true).apply();
        Log.i(TAG, "Repository cloned to private ~/ncrox; no repository code was run");
    }

    private static int run(File executable, String[] args, File prefix, File home, File log) throws Exception {
        String[] command = new String[args.length + 1];
        command[0] = executable.getAbsolutePath();
        System.arraycopy(args, 0, command, 1, args.length);
        ProcessBuilder builder = new ProcessBuilder(command).directory(home).redirectErrorStream(true);
        Map<String, String> env = builder.environment();
        env.clear();
        env.put("PREFIX", prefix.getAbsolutePath());
        env.put("HOME", home.getAbsolutePath());
        env.put("PATH", new File(prefix, "bin").getAbsolutePath());
        env.put("LD_LIBRARY_PATH", new File(prefix, "lib").getAbsolutePath());
        env.put("TMPDIR", new File(prefix, "tmp").getAbsolutePath());
        env.put("LANG", "C.UTF-8");
        env.put("GIT_CONFIG_NOSYSTEM", "1");
        env.put("GIT_CONFIG_GLOBAL", "/dev/null");
        env.put("GIT_TERMINAL_PROMPT", "0");
        env.put("GIT_ALLOW_PROTOCOL", "https");
        Process process = builder.start();
        try (InputStream output = process.getInputStream(); FileOutputStream logStream = new FileOutputStream(log, true)) {
            byte[] buffer = new byte[4096];
            int count;
            while ((count = output.read(buffer)) != -1) logStream.write(buffer, 0, count);
            logStream.flush();
        }
        return process.waitFor();
    }

    private static void deleteTreeWithin(File item, File root) throws Exception {
        if (!item.exists()) return;
        String rootPath = root.getCanonicalPath();
        String itemPath = item.getCanonicalPath();
        if (!itemPath.equals(rootPath) && !itemPath.startsWith(rootPath + File.separator)) {
            // Do not follow symlinks from an untrusted partial checkout.
            if (!item.delete()) throw new IllegalStateException("Cannot remove unsafe symlink");
            return;
        }
        if (item.isDirectory()) {
            File[] children = item.listFiles();
            if (children == null) throw new IllegalStateException("Cannot enumerate partial clone");
            for (File child : children) deleteTreeWithin(child, root);
        }
        if (!item.delete()) throw new IllegalStateException("Cannot clean partial clone");
    }
}
