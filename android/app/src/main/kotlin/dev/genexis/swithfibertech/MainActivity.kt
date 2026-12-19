package dev.genexis.swithfibertech

import android.Manifest
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.os.BatteryManager
import android.os.Build
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
  // Gene - Dec, 19, 2026: handle Android 13+ POST_NOTIFICATIONS runtime requests over a small channel
  private var pendingNotificationResult: MethodChannel.Result? = null

  override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
    super.configureFlutterEngine(flutterEngine)
    MethodChannel(
      flutterEngine.dartExecutor.binaryMessenger,
      "dev.genexis.swithfibertech/device_battery",
    ).setMethodCallHandler { call, result ->
      if (call.method == "getBatteryInfo") {
        val statusIntent = applicationContext.registerReceiver(
          null,
          IntentFilter(Intent.ACTION_BATTERY_CHANGED),
        )
        val level = statusIntent?.getIntExtra(BatteryManager.EXTRA_LEVEL, -1) ?: -1
        val scale = statusIntent?.getIntExtra(BatteryManager.EXTRA_SCALE, -1) ?: -1
        val pct = if (level >= 0 && scale > 0) ((level * 100f) / scale).toInt().coerceIn(0, 100) else null
        val status = statusIntent?.getIntExtra(BatteryManager.EXTRA_STATUS, -1) ?: -1
        val isCharging = status == BatteryManager.BATTERY_STATUS_CHARGING ||
          status == BatteryManager.BATTERY_STATUS_FULL
        result.success(mapOf("batteryPct" to pct, "isCharging" to isCharging))
      } else {
        result.notImplemented()
      }
    }

    // Gene - Dec, 19, 2026: check and request POST_NOTIFICATIONS so the tracking notification shows on Android 13+
    MethodChannel(
      flutterEngine.dartExecutor.binaryMessenger,
      "dev.genexis.swithfibertech/android_permissions",
    ).setMethodCallHandler { call, result ->
      when (call.method) {
        "hasNotificationPermission" -> {
          val granted = Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU ||
            ContextCompat.checkSelfPermission(
              this,
              Manifest.permission.POST_NOTIFICATIONS,
            ) == PackageManager.PERMISSION_GRANTED
          result.success(granted)
        }
        "requestNotificationPermission" -> {
          if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) {
            result.success(true)
            return@setMethodCallHandler
          }
          val alreadyGranted = ContextCompat.checkSelfPermission(
            this,
            Manifest.permission.POST_NOTIFICATIONS,
          ) == PackageManager.PERMISSION_GRANTED
          if (alreadyGranted) {
            result.success(true)
            return@setMethodCallHandler
          }
          pendingNotificationResult?.success(false)
          pendingNotificationResult = result
          ActivityCompat.requestPermissions(
            this,
            arrayOf(Manifest.permission.POST_NOTIFICATIONS),
            NOTIFICATION_PERMISSION_REQUEST_CODE,
          )
        }
        else -> result.notImplemented()
      }
    }
  }

  override fun onRequestPermissionsResult(
    requestCode: Int,
    permissions: Array<out String>,
    grantResults: IntArray,
  ) {
    if (requestCode == NOTIFICATION_PERMISSION_REQUEST_CODE) {
      val granted = grantResults.isNotEmpty() &&
        grantResults[0] == PackageManager.PERMISSION_GRANTED
      pendingNotificationResult?.success(granted)
      pendingNotificationResult = null
    }
    super.onRequestPermissionsResult(requestCode, permissions, grantResults)
  }

  companion object {
    private const val NOTIFICATION_PERMISSION_REQUEST_CODE = 4109
  }
}
