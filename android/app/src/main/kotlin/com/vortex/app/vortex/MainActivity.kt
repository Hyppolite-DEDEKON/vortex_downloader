package com.vortex.app.vortex

import android.content.Intent
import android.os.Bundle
import android.util.Log
import io.flutter.embedding.android.FlutterActivity

class MainActivity : FlutterActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        logShareIntent(intent, "onCreate")
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        logShareIntent(intent, "onNewIntent")
    }

    private fun logShareIntent(intent: Intent?, tag: String) {
        if (intent == null) return
        val action = intent.action ?: return
        if (action != Intent.ACTION_SEND && action != Intent.ACTION_VIEW) return
        val text = intent.getStringExtra(Intent.EXTRA_TEXT)
        val type = intent.type
        val data = intent.dataString
        Log.i(
            "vortex.share.native",
            "$tag action=$action type=$type data=$data text=${text?.take(200)}",
        )
        val extras = intent.extras ?: return
        for (key in extras.keySet()) {
            val value = extras.get(key)
            val preview = when (value) {
                is CharSequence -> value.toString().take(300)
                else -> value?.toString()?.take(300)
            }
            Log.i("vortex.share.native", "$tag extra[$key]=$preview")
        }
    }
}