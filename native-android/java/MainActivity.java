package com.friendshub.app;

import android.os.Bundle;
import com.getcapacitor.BridgeActivity;

public class MainActivity extends BridgeActivity {
    @Override
    public void onCreate(Bundle savedInstanceState) {
        registerPlugin(FHNativePlugin.class);
        super.onCreate(savedInstanceState);
        try {
            // allow notification / ringtone sounds inside the WebView without a prior tap
            getBridge().getWebView().getSettings().setMediaPlaybackRequiresUserGesture(false);
        } catch (Throwable ignored) {
        }
    }
}
