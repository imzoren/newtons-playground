package org.godotengine.godot.plugin;

import android.content.Context;
import android.net.ConnectivityManager;
import android.net.Network;
import android.net.NetworkRequest;
import android.util.Log;

import org.godotengine.godot.Godot;
import org.godotengine.godot.plugin.UsedByGodot;

import java.util.HashSet;
import java.util.Set;

/**
 * THE ANDROID CONNECTIVITY PLUGIN.
 *
 * ## WHAT IT DOES
 *
 * Reports when the device's network state changes, in near real time, so
 * the app's offline queue can react to "internet is back" instead of
 * discovering it on its next timer tick.
 *
 * It registers a {@link ConnectivityManager.NetworkCallback} for the
 * lifetime of the process and emits two signals to GDScript:
 *
 *   network_available    a network appeared (Wi-Fi, cellular, ...)
 *   network_unavailable  the last network went away
 *
 * GDScript also calls {@link #is_network_available()} directly. That is a
 * cheap local read with no network traffic: it exists so the app can
 * notice a transition even if a signal were ever missed, without polling
 * the network itself.
 *
 * ## WHAT IT DOES NOT CLAIM
 *
 * `network_available` means the OS reports a usable network path. It does
 * NOT mean the internet works (captive portals) or that our backend is
 * reachable. The GDScript side therefore always confirms with a real
 * health request before forcing a sync drain; this plugin only provides
 * the prompt wake-up. The distinction matters on school Wi-Fi.
 *
 * ## THREADING
 *
 * Network callbacks arrive on a binder thread. Signals are emitted via
 * {@link #runOnUiThread(Runnable)} so the engine sees them on the thread
 * it expects; the state read by {@link #is_network_available()} is a
 * volatile boolean, safe from any thread.
 */
public class ConnectivityPlugin extends GodotPlugin {

    private static final String TAG = "ConnectivityPlugin";

    private final ConnectivityManager connectivityManager;
    private volatile boolean networkAvailable = false;

    private final ConnectivityManager.NetworkCallback callback =
            new ConnectivityManager.NetworkCallback() {
                @Override
                public void onAvailable(Network network) {
                    refreshState();
                }

                @Override
                public void onLost(Network network) {
                    // Losing one network (say, Wi-Fi handing over to
                    // cellular) is not losing connectivity: refreshState
                    // re-reads the active network instead of assuming.
                    refreshState();
                }
            };

    public ConnectivityPlugin(Godot godot) {
        super(godot);
        ConnectivityManager manager = null;
        try {
            Context context = godot.getActivity();
            if (context != null) {
                manager = (ConnectivityManager)
                        context.getSystemService(Context.CONNECTIVITY_SERVICE);
            }
        } catch (Throwable failure) {
            Log.w(TAG, "could not reach the connectivity service ("
                    + failure.getClass().getSimpleName() + ")");
        }
        connectivityManager = manager;
        // EVERY framework call below is guarded: a SecurityException here
        // (missing ACCESS_NETWORK_STATE on some builds) must degrade to
        // "state unknown", never fail plugin registration - the engine
        // would drop the whole plugin and the app would silently lose
        // event-driven reconnect. Observed on-device 2026-12-11.
        networkAvailable = queryActiveNetwork();
        if (manager != null) {
            try {
                manager.registerNetworkCallback(
                        new NetworkRequest.Builder().build(), callback);
            } catch (Throwable failure) {
                // Without the callback the GDScript side still has its
                // timer fallback; is_network_available() keeps working.
                Log.w(TAG, "could not register the network callback ("
                        + failure.getClass().getSimpleName() + ")");
            }
        }
    }

    /** Active-network presence, or false when it may not be asked. */
    private boolean queryActiveNetwork() {
        try {
            return connectivityManager != null
                    && connectivityManager.getActiveNetwork() != null;
        } catch (Throwable failure) {
            Log.w(TAG, "could not query the active network ("
                    + failure.getClass().getSimpleName() + ")");
            return false;
        }
    }

    @Override
    public String getPluginName() {
        // Must match the org.godotengine.plugin.v2. meta-data name in the
        // AndroidManifest, or the engine refuses to register the plugin.
        return "NewtonConnectivity";
    }

    @Override
    public Set<SignalInfo> getPluginSignals() {
        // Declaring the signals is what lets GDScript connect() to them.
        Set<SignalInfo> signals = new HashSet<>();
        signals.add(new SignalInfo("network_available"));
        signals.add(new SignalInfo("network_unavailable"));
        return signals;
    }

    /** The OS-reported network state, right now. No network traffic. */
    @UsedByGodot
    public boolean is_network_available() {
        return networkAvailable;
    }

    /**
     * Re-reads the active network and emits on a real transition only, so
     * a Wi-Fi/cellular handover (or a callback replay at registration)
     * never looks like a disconnect-and-reconnect to the app.
     */
    private void refreshState() {
        boolean now = queryActiveNetwork();
        if (now == networkAvailable) {
            return;
        }
        networkAvailable = now;
        final boolean announce = now;
        runOnUiThread(new Runnable() {
            @Override
            public void run() {
                emitSignal(announce ? "network_available" : "network_unavailable");
            }
        });
    }
}
