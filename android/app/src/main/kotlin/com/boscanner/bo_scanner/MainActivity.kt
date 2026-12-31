package com.boscanner.bo_scanner

import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Parcelable
import android.provider.Settings
import androidx.core.content.FileProvider
import androidx.core.content.IntentCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

/** Own class, so that it does not clash with the providers of plugins. */
class UpdateFileProvider : FileProvider()

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "boscanner/app_update")
            .setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "canInstallPackages" -> result.success(canInstallPackages())
                        "openInstallPermissionSettings" -> {
                            openInstallPermissionSettings()
                            result.success(null)
                        }
                        "installApk" -> {
                            installApk(File(call.arguments as String))
                            result.success(null)
                        }
                        else -> result.notImplemented()
                    }
                } catch (e: Exception) {
                    result.error("UPDATE_ERROR", e.message, null)
                }
            }
    }

    private fun canInstallPackages() =
        Build.VERSION.SDK_INT < Build.VERSION_CODES.O || packageManager.canRequestPackageInstalls()

    private fun openInstallPermissionSettings() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val app = Uri.parse("package:$packageName")
        startActivity(Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, app))
    }

    private fun installApk(apk: File) {
        val uri = FileProvider.getUriForFile(this, "$packageName.update_provider", apk)
        startActivity(
            Intent(Intent.ACTION_VIEW)
                .setDataAndType(uri, "application/vnd.android.package-archive")
                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION),
        )
    }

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
