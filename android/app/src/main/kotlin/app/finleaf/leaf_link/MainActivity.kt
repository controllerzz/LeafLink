package app.finleaf.leaf_link

import android.content.ActivityNotFoundException
import android.content.ClipData
import android.content.Intent
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.os.Build
import android.view.WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException
import java.net.Inet4Address
import java.net.NetworkInterface
import java.net.SocketException

class LeafReportProvider : FileProvider()

class MainActivity : FlutterActivity() {
    private var ble: LeafBle? = null
    private var sharing: MethodChannel? = null

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        ble?.onRequestPermissionsResult(requestCode, permissions, grantResults)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        window.clearFlags(FLAG_KEEP_SCREEN_ON)
        sharing?.setMethodCallHandler(null)
        sharing = null
        ble?.dispose()
        ble = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        ble = LeafBle(this, flutterEngine.dartExecutor.binaryMessenger)
        sharing = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "leaflink/share")
        sharing?.setMethodCallHandler { call, result ->
            if (call.method != "file") result.notImplemented()
            else shareReport(call.arguments as? String, result)
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "leaflink/display")
            .setMethodCallHandler { call, result ->
                if (call.method != "keepAwake" || call.arguments !is Boolean) {
                    result.notImplemented()
                } else {
                    if (call.arguments == true) window.addFlags(FLAG_KEEP_SCREEN_ON)
                    else window.clearFlags(FLAG_KEEP_SCREEN_ON)
                    result.success(null)
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "leaflink/wifi")
            .setMethodCallHandler { call, result ->
                if (call.method != "localAddress") {
                    result.notImplemented()
                } else {
                    val target = call.arguments as? String
                    result.success(try {
                        target?.let { localAddress(it) }
                    } catch (_: SecurityException) {
                        null
                    } catch (_: SocketException) {
                        null // The interface disappeared during the lookup.
                    })
                }
            }
    }

    private fun shareReport(path: String?, result: MethodChannel.Result) {
        val report = try {
            path?.let { File(it) }?.takeIf { file ->
                file.isAbsolute &&
                    file.parentFile == File(cacheDir, "leaflink-share") &&
                    file.name.matches(Regex("""LeafLink-[^/\\\p{Cc}]+\.(html|csv)""")) &&
                    file.canonicalFile == File(cacheDir.canonicalFile, "leaflink-share/${file.name}") &&
                    file.isFile && file.canRead()
            }
        } catch (_: IOException) {
            null
        } catch (_: SecurityException) {
            null
        }
        if (report == null) {
            result.error("invalid_file", "Файл недоступен", null)
            return
        }
        if (isFinishing || isDestroyed) {
            result.error("unavailable", "Окно недоступно", null)
            return
        }
        try {
            val uri = FileProvider.getUriForFile(this, "$packageName.reports", report)
            val send = Intent(Intent.ACTION_SEND).apply {
                type = if (report.extension == "csv") "text/csv" else "text/html"
                putExtra(Intent.EXTRA_STREAM, uri)
                clipData = ClipData.newRawUri("LeafLink", uri)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            startActivity(Intent.createChooser(send, null))
            result.success(null)
        } catch (_: ActivityNotFoundException) {
            result.error("unavailable", "Нет приложений для отправки", null)
        } catch (_: RuntimeException) {
            result.error("share_failed", "Не удалось передать файл", null)
        }
    }

    // One snapshot per connection attempt. A local-only Wi-Fi network may be
    // connected alongside the default cellular network without INTERNET.
    @Suppress("DEPRECATION")
    private fun localAddress(host: String): String? {
        val target = ipv4(host) ?: return null
        val manager = getSystemService(CONNECTIVITY_SERVICE) as? ConnectivityManager ?: return null
        var bestPrefix = 0
        var best: String? = null
        for (network in manager.allNetworks) {
            val link = manager.getLinkProperties(network) ?: continue
            if (link.linkAddresses.any { it.address.hostAddress == host }) return null
            val capabilities = manager.getNetworkCapabilities(network) ?: continue
            if (!capabilities.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) ||
                capabilities.hasTransport(NetworkCapabilities.TRANSPORT_VPN)
            ) continue
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P &&
                !capabilities.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_SUSPENDED)
            ) continue
            val name = link.interfaceName ?: continue
            if (NetworkInterface.getByName(name)?.isUp != true) continue
            for (address in link.linkAddresses) {
                val prefix = address.prefixLength
                if (address.address !is Inet4Address || prefix <= bestPrefix || prefix > 30) continue
                val text = address.address.hostAddress ?: continue
                val source = ipv4(text) ?: continue
                val hosts = 0xffffffffL ushr prefix
                if ((source xor target) > hosts) continue
                if ((source and hosts) == 0L || (source and hosts) == hosts) continue
                if ((target and hosts) == 0L || (target and hosts) == hosts) continue
                bestPrefix = prefix
                best = text
            }
        }
        return best
    }

    // Parse numeric IPv4 only. Never resolve a supplied string through DNS.
    private fun ipv4(text: String): Long? {
        if (text.length !in 7..15) return null
        val parts = text.split('.')
        if (parts.size != 4) return null
        var value = 0L
        for (part in parts) {
            val octet = part.toIntOrNull() ?: return null
            if (octet !in 0..255 || octet.toString() != part) return null
            value = (value shl 8) or octet.toLong()
        }
        val first = value ushr 24
        return value.takeIf { first in 1L..223L && first != 127L }
    }
}
