package com.boscanner.bo_scanner

import android.content.Intent
import android.net.Uri
import android.os.Bundle
import android.os.Parcelable
import androidx.core.content.IntentCompat
import io.flutter.embedding.android.FlutterActivity

class MainActivity : FlutterActivity() {
    // share_plus opens the share sheet through this activity but offers no way to
    // put an app first, so its intent is completed on the way out.
    override fun startActivityForResult(intent: Intent, requestCode: Int, options: Bundle?) {
        if (intent.action == Intent.ACTION_CHOOSER) putZaloFirst(intent)
        super.startActivityForResult(intent, requestCode, options)
    }

    /** Documents mostly go out by Zalo. Without it the sheet stays as it was. */
    private fun putZaloFirst(chooser: Intent) {
        val send = IntentCompat.getParcelableExtra(chooser, Intent.EXTRA_INTENT, Intent::class.java)
            ?: return
        val zalo = Intent(send).setPackage(ZALO)
        zalo.component = zalo.resolveActivity(packageManager) ?: return
        for (uri in filesOf(send)) {
            grantUriPermission(ZALO, uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        chooser.putExtra(Intent.EXTRA_INITIAL_INTENTS, arrayOf<Parcelable>(zalo))
    }

    private fun filesOf(send: Intent): List<Uri> =
        if (send.action == Intent.ACTION_SEND_MULTIPLE) {
            IntentCompat.getParcelableArrayListExtra(send, Intent.EXTRA_STREAM, Uri::class.java)
                .orEmpty()
        } else {
            listOfNotNull(
                IntentCompat.getParcelableExtra(send, Intent.EXTRA_STREAM, Uri::class.java),
            )
        }

    private companion object {
        const val ZALO = "com.zing.zalo"
    }
}
