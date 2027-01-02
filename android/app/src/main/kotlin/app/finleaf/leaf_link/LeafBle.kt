package app.finleaf.leaf_link

import android.Manifest
import android.annotation.SuppressLint
import android.app.Activity
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothGatt
import android.bluetooth.BluetoothGattCallback
import android.bluetooth.BluetoothGattCharacteristic as Characteristic
import android.bluetooth.BluetoothGattDescriptor as Descriptor
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothProfile
import android.bluetooth.BluetoothStatusCodes
import android.bluetooth.le.BluetoothLeScanner
import android.bluetooth.le.ScanCallback
import android.bluetooth.le.ScanResult
import android.bluetooth.le.ScanSettings
import android.content.pm.PackageManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.UUID

/** One BLE UART link. Channel calls and all link state changes run on the main thread. */
@SuppressLint("MissingPermission")
@Suppress("DEPRECATION")
class LeafBle(private val activity: Activity, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "leaflink/ble")
    private val main = Handler(Looper.getMainLooper())
    private val adapter: BluetoothAdapter?
        get() = activity.getSystemService(BluetoothManager::class.java)?.adapter

    private class Pending(val call: MethodCall, val reply: MethodChannel.Result)
    private var pending: Pending? = null
    private var permissionCode = 0
    private var nextCode = 0x4B00
    private var scanner: BluetoothLeScanner? = null
    private var scanCallback: ScanCallback? = null
    private var gatt: BluetoothGatt? = null
    private var input: Characteristic? = null
    private var output: Characteristic? = null
    private var subscribed = false

    private val timeout = Runnable { fail("timeout") }
    private val scanEnd = Runnable {
        guarded {
            when {
                adapter?.isEnabled != true -> fail("off")
                else -> {
                    stopScan()
                    val rows = found.values.sortedByDescending { it["rssi"] as Int }
                    found.clear()
                    finish()?.success(rows)
                }
            }
        }
    }
    private val found = mutableMapOf<String, Map<String, Any>>()

    init {
        channel.setMethodCallHandler { call, result ->
            when {
                call.method == "close" -> {
                    fail("disconnected", notify = false)
                    result.success(null)
                }
                call.method !in listOf("scan", "connect", "write") -> result.notImplemented()
                pending != null -> result.error("unsupported", "Дождитесь завершения операции Bluetooth.", null)
                else -> {
                    if (call.method != "write" && gatt != null) fail("disconnected", notify = false)
                    pending = Pending(call, result)
                    guarded { start(call) }
                }
            }
        }
    }

    private fun start(call: MethodCall) {
        if (!activity.packageManager.hasSystemFeature(PackageManager.FEATURE_BLUETOOTH_LE)) {
            return fail("unsupported")
        }
        val required = when {
            Build.VERSION.SDK_INT >= 31 -> arrayOf(
                Manifest.permission.BLUETOOTH_SCAN, Manifest.permission.BLUETOOTH_CONNECT
            )
            call.method == "scan" -> arrayOf(Manifest.permission.ACCESS_FINE_LOCATION)
            else -> emptyArray()
        }
        if (required.any { activity.checkSelfPermission(it) != PackageManager.PERMISSION_GRANTED }) {
            if (call.method == "write") return fail("denied")
            permissionCode = nextCode++
            if (nextCode > 0x4BFF) nextCode = 0x4B00
            main.postDelayed(timeout, 60_000)
            activity.requestPermissions(required, permissionCode)
            return
        }
        execute(call)
    }

    fun onRequestPermissionsResult(
        requestCode: Int, permissions: Array<out String>, grantResults: IntArray
    ) {
        if (permissionCode == 0 || requestCode != permissionCode) return
        permissionCode = 0
        main.removeCallbacks(timeout)
        val current = pending ?: return
        guarded {
            if (grantResults.isEmpty() || grantResults.size != permissions.size ||
                grantResults.any { it != PackageManager.PERMISSION_GRANTED }
            ) fail("denied") else execute(current.call)
        }
    }

    private fun execute(call: MethodCall) {
        val radio = adapter ?: return fail("unsupported")
        if (!radio.isEnabled) return fail("off")
        when (call.method) {
            "scan" -> scan(
                radio.bluetoothLeScanner ?: return fail("off"),
                includeUnnamed = call.argument<Boolean>("includeUnnamed") == true
            )
            "connect" -> {
                val id = (call.arguments as? String ?: call.argument<String>("id"))
                    ?.trim()?.uppercase()
                if (id == null || !BluetoothAdapter.checkBluetoothAddress(id)) {
                    return fail("notFound")
                }
                main.postDelayed(timeout, 15_000)
                gatt = radio.getRemoteDevice(id).connectGatt(
                    activity, false, callback, BluetoothDevice.TRANSPORT_LE
                )
                if (gatt == null) fail("notFound")
            }
            "write" -> {
                val bytes = call.arguments as? ByteArray ?: return fail("unsupported")
                if (bytes.size !in 1..20) return fail("unsupported")
                val link = gatt ?: return fail("disconnected")
                val tx = output ?: return fail("disconnected")
                if (!subscribed) return fail("disconnected")
                val type = if (tx.has(Characteristic.PROPERTY_WRITE)) {
                    Characteristic.WRITE_TYPE_DEFAULT
                } else Characteristic.WRITE_TYPE_NO_RESPONSE
                main.postDelayed(timeout, 5_000)
                val sent = if (Build.VERSION.SDK_INT >= 33) {
                    link.writeCharacteristic(tx, bytes, type) == BluetoothStatusCodes.SUCCESS
                } else {
                    tx.writeType = type
                    tx.setValue(bytes) && link.writeCharacteristic(tx)
                }
                if (!sent) fail("disconnected")
            }
        }
    }

    private fun scan(le: BluetoothLeScanner, includeUnnamed: Boolean) {
        val listener = object : ScanCallback() {
            override fun onScanResult(callbackType: Int, result: ScanResult) {
                main.post {
                    if (scanCallback !== this) return@post
                    guarded {
                        val name = result.scanRecord?.deviceName?.trim()?.takeIf { it.isNotEmpty() }
                            ?: result.device.name?.trim()?.takeIf { it.isNotEmpty() }
                        if (name == null && !includeUnnamed) return@guarded
                        val id = result.device.address
                        val label = name ?: found[id]?.get("name") ?: ""
                        found[id] = mapOf("id" to id, "name" to label, "rssi" to result.rssi)
                    }
                }
            }

            override fun onBatchScanResults(results: MutableList<ScanResult>) {
                results.forEach { onScanResult(ScanSettings.CALLBACK_TYPE_ALL_MATCHES, it) }
            }

            override fun onScanFailed(errorCode: Int) {
                main.post {
                    if (scanCallback === this) {
                        fail(if (errorCode == SCAN_FAILED_FEATURE_UNSUPPORTED) "unsupported" else "notFound")
                    }
                }
            }
        }
        scanner = le
        scanCallback = listener
        val settings = ScanSettings.Builder().setScanMode(ScanSettings.SCAN_MODE_LOW_LATENCY).build()
        le.startScan(null, settings, listener)
        main.postDelayed(scanEnd, 4_000)
    }

    private fun stopScan() {
        main.removeCallbacks(scanEnd)
        val listener = scanCallback ?: return
        val le = scanner
        scanner = null
        scanCallback = null
        runCatching { le?.stopScan(listener) }
    }

    private fun uuid(value: String): UUID = UUID.fromString(
        if (value.length == 4) "0000$value-0000-1000-8000-00805f9b34fb" else value
    )

    private val cccd = uuid("2902")
    private val nordic = "-B5A3-F393-E0A9-E50E24DCCA9E"
    private val vgate = "BEF8D6C9-9C21-4C9E-B632-BD58C1009F9F"
    // Service, receive, transmit. Never probe arbitrary writable characteristics.
    private val profiles = listOf(
        Triple("FFF0", "FFF1", "FFF2"),
        Triple("FFE0", "FFE1", "FFE2"),
        Triple("FFE0", "FFE1", "FFE1"),
        Triple("18F0", "2AF0", "2AF1"),
        Triple("E7810A71-73AE-499D-8C15-FAA9AEF0C3F2", vgate, vgate),
        Triple("6E400001$nordic", "6E400003$nordic", "6E400002$nordic")
    )

    private fun Characteristic.has(flag: Int) = properties and flag != 0
    private fun Characteristic.shortId(): String {
        val s = uuid.toString().uppercase()
        return if (s.startsWith("0000")) s.substring(4, 8) else s.take(8)
    }

    private fun subscribe(link: BluetoothGatt) {
        for ((serviceId, rxId, txId) in profiles) {
            val service = link.getService(uuid(serviceId)) ?: continue
            val rx = service.getCharacteristic(uuid(rxId)) ?: continue
            val tx = service.getCharacteristic(uuid(txId)) ?: continue
            if (!tx.has(Characteristic.PROPERTY_WRITE or Characteristic.PROPERTY_WRITE_NO_RESPONSE)) continue
            val config = when {
                rx.has(Characteristic.PROPERTY_NOTIFY) -> Descriptor.ENABLE_NOTIFICATION_VALUE
                rx.has(Characteristic.PROPERTY_INDICATE) -> Descriptor.ENABLE_INDICATION_VALUE
                else -> continue
            }
            val descriptor = rx.getDescriptor(cccd) ?: continue
            if (!link.setCharacteristicNotification(rx, true)) continue
            input = rx
            output = tx
            val sent = if (Build.VERSION.SDK_INT >= 33) {
                link.writeDescriptor(descriptor, config) == BluetoothStatusCodes.SUCCESS
            } else descriptor.setValue(config) && link.writeDescriptor(descriptor)
            if (!sent) fail("unsupported")
            return
        }
        fail("unsupported")
    }

    // Dropping references before disconnect makes late callbacks harmless even
    // when the next connection targets the very same device.
    private fun dispatch(link: BluetoothGatt, task: () -> Unit) {
        main.post { if (gatt === link) guarded(task) }
    }

    private val callback = object : BluetoothGattCallback() {
        override fun onConnectionStateChange(link: BluetoothGatt, status: Int, newState: Int) {
            dispatch(link) {
                if (status != BluetoothGatt.GATT_SUCCESS || newState == BluetoothProfile.STATE_DISCONNECTED) {
                    channel.invokeMethod("linkIssue", mapOf("kind" to "gatt", "code" to status))
                    fail(if (adapter?.isEnabled != true) "off" else "disconnected")
                } else if (newState == BluetoothProfile.STATE_CONNECTED && !link.discoverServices()) {
                    fail("unsupported")
                }
            }
        }

        override fun onServicesDiscovered(link: BluetoothGatt, status: Int) {
            dispatch(link) {
                if (pending?.call?.method != "connect" || input != null) return@dispatch
                if (status == BluetoothGatt.GATT_SUCCESS) subscribe(link) else fail("unsupported")
            }
        }

        override fun onDescriptorWrite(link: BluetoothGatt, descriptor: Descriptor, status: Int) {
            dispatch(link) {
                val rx = input ?: return@dispatch
                val tx = output ?: return@dispatch
                if (descriptor.uuid != cccd || descriptor.characteristic !== rx || subscribed) return@dispatch
                if (status != BluetoothGatt.GATT_SUCCESS) return@dispatch fail("unsupported")
                val name = link.device.name?.trim()?.takeIf { it.isNotEmpty() } ?: "ELM327"
                subscribed = true
                finish()?.success("$name ${rx.shortId()}/${tx.shortId()}")
            }
        }

        override fun onCharacteristicWrite(link: BluetoothGatt, characteristic: Characteristic, status: Int) {
            dispatch(link) {
                if (pending?.call?.method != "write" || characteristic !== output) return@dispatch
                if (status == BluetoothGatt.GATT_SUCCESS) finish()?.success(null) else fail("disconnected")
            }
        }

        @Suppress("OVERRIDE_DEPRECATION")
        override fun onCharacteristicChanged(link: BluetoothGatt, characteristic: Characteristic) {
            val bytes = characteristic.value?.copyOf() ?: return
            receive(link, characteristic, bytes)
        }

        override fun onCharacteristicChanged(link: BluetoothGatt, characteristic: Characteristic, value: ByteArray) {
            receive(link, characteristic, value.copyOf())
        }

        override fun onServiceChanged(link: BluetoothGatt) {
            dispatch(link) { fail("disconnected") }
        }
    }

    private fun receive(link: BluetoothGatt, rx: Characteristic, bytes: ByteArray) {
        dispatch(link) {
            if (subscribed && input === rx && bytes.isNotEmpty()) channel.invokeMethod("bytes", bytes)
        }
    }

    private fun guarded(task: () -> Unit) {
        try {
            task()
        } catch (_: SecurityException) {
            fail("denied")
        } catch (_: IllegalArgumentException) {
            fail("unsupported")
        } catch (_: RuntimeException) {
            fail("disconnected")
        }
    }

    private fun finish(): MethodChannel.Result? {
        main.removeCallbacks(timeout)
        permissionCode = 0
        val result = pending?.reply
        pending = null
        return result
    }

    private fun fail(code: String, notify: Boolean = true) {
        val sendEvent = notify && subscribed
        val old = gatt
        gatt = null
        input = null
        output = null
        subscribed = false
        stopScan()
        found.clear()
        runCatching { old?.disconnect() }
        runCatching { old?.close() }
        val message = when (code) {
            "denied" -> if (Build.VERSION.SDK_INT >= 31) {
                "Разрешите LeafLink доступ к устройствам поблизости."
            } else "Для поиска Bluetooth на этой версии Android нужен доступ к местоположению."
            "off" -> "Включите Bluetooth в настройках телефона."
            "notFound" -> "Повторите поиск Bluetooth-адаптера."
            "unsupported" -> "Совместимый интерфейс Bluetooth LE недоступен."
            "timeout" -> "Время ожидания Bluetooth истекло."
            else -> "Подключение Bluetooth закрыто."
        }
        finish()?.error(code, message, null)
        if (sendEvent) channel.invokeMethod("disconnected", message)
    }

    fun dispose() {
        channel.setMethodCallHandler(null)
        fail("disconnected", notify = false)
    }
}
