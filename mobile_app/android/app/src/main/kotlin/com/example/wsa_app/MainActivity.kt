package com.example.wsa_app

import android.Manifest
import android.app.Activity
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.media.AudioAttributes
import android.media.Ringtone
import android.media.RingtoneManager
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import android.net.wifi.WifiManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.telephony.SmsManager
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.net.DatagramPacket
import java.net.DatagramSocket
import java.net.Inet4Address
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.NetworkInterface
import java.util.Collections
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger

class MainActivity : FlutterActivity() {
    // Plays the phone's own ringtone for the fake call (no plugin needed).
    private var ringtone: Ringtone? = null
    private val mainHandler = Handler(Looper.getMainLooper())
    private val ioExecutor = Executors.newCachedThreadPool()
    private val smsRequestCounter = AtomicInteger(1)

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "wsa/fake_call_ringer")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "start" -> { startRinging(); result.success(null) }
                    "stop" -> { stopRinging(); result.success(null) }
                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "wsa/sms")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "canSendSms" -> result.success(hasSmsPermission() && hasTelephony())
                    "sendSms" -> {
                        val phone = call.argument<String>("phone")?.trim().orEmpty()
                        val message = call.argument<String>("message").orEmpty()
                        sendSmsViaPhone(phone, message, result)
                    }
                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "wsa/network_discovery")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "discover" -> {
                        val port = call.argument<Int>("port") ?: 5000
                        val discoveryPort = call.argument<Int>("discoveryPort") ?: 5001
                        val hostname = call.argument<String>("hostname") ?: "kavach.local"
                        val timeoutMs = call.argument<Int>("timeoutMs") ?: 1600
                        discoverBackend(port, discoveryPort, hostname, timeoutMs, result)
                    }
                    "getLocalSubnets" -> {
                        ioExecutor.execute {
                            val subnets = collectLocalSubnets()
                            mainHandler.post { result.success(subnets) }
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    // ---------- Fake Call Ringer ----------
    private fun startRinging() {
        stopRinging()
        val uri = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_RINGTONE)
        val r = RingtoneManager.getRingtone(applicationContext, uri) ?: return
        r.audioAttributes = AudioAttributes.Builder()
            .setUsage(AudioAttributes.USAGE_NOTIFICATION_RINGTONE)
            .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
            .build()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) r.isLooping = true
        r.play()
        ringtone = r
    }

    private fun stopRinging() {
        ringtone?.stop()
        ringtone = null
    }

    // ---------- Host Phone SMS ----------
    private fun hasSmsPermission(): Boolean =
        ContextCompat.checkSelfPermission(this, Manifest.permission.SEND_SMS) ==
            PackageManager.PERMISSION_GRANTED

    private fun hasTelephony(): Boolean =
        packageManager.hasSystemFeature(PackageManager.FEATURE_TELEPHONY) ||
            getSmsManager() != null

    @Suppress("DEPRECATION")
    private fun getSmsManager(): SmsManager? = try {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            applicationContext.getSystemService(SmsManager::class.java)
        } else {
            SmsManager.getDefault()
        }
    } catch (_: Exception) {
        null
    }

    private fun sendSmsViaPhone(
        phone: String,
        message: String,
        result: MethodChannel.Result,
    ) {
        if (!hasSmsPermission()) {
            result.success(
                mapOf(
                    "ok" to false,
                    "status" to "failed",
                    "detail" to "SMS permission not granted on phone",
                )
            )
            return
        }
        if (phone.isEmpty() || message.isEmpty()) {
            result.success(
                mapOf(
                    "ok" to false,
                    "status" to "failed",
                    "detail" to "Missing phone number or message",
                )
            )
            return
        }

        val smsManager = getSmsManager()
        if (smsManager == null) {
            result.success(
                mapOf(
                    "ok" to false,
                    "status" to "failed",
                    "detail" to "No SMS hardware available on this device",
                )
            )
            return
        }

        val reqId = smsRequestCounter.getAndIncrement()
        val action = "${packageName}.SMS_SENT_$reqId"
        val finished = AtomicBoolean(false)
        val parts = smsManager.divideMessage(message)
        if (parts.isEmpty()) {
            result.success(
                mapOf(
                    "ok" to false,
                    "status" to "failed",
                    "detail" to "Empty SMS message",
                )
            )
            return
        }

        val remaining = AtomicInteger(parts.size)
        val anyFailure = AtomicBoolean(false)
        var failureDetail = "Carrier failed to send SMS"
        lateinit var receiver: BroadcastReceiver

        fun complete(ok: Boolean, status: String, detail: String) {
            if (!finished.compareAndSet(false, true)) return
            mainHandler.post {
                try {
                    unregisterReceiver(receiver)
                } catch (_: Exception) {
                }
                result.success(
                    mapOf(
                        "ok" to ok,
                        "status" to status,
                        "detail" to detail,
                    )
                )
            }
        }

        receiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context?, intent: Intent?) {
                if (resultCode != Activity.RESULT_OK) {
                    anyFailure.set(true)
                    failureDetail = when (resultCode) {
                        SmsManager.RESULT_ERROR_NO_SERVICE -> "No cellular service"
                        SmsManager.RESULT_ERROR_RADIO_OFF -> "Cellular radio is off (Airplane mode)"
                        SmsManager.RESULT_ERROR_NULL_PDU -> "Invalid SMS PDU"
                        SmsManager.RESULT_ERROR_GENERIC_FAILURE -> "SMS generic failure (check SIM/balance)"
                        else -> "SMS send failed (code $resultCode)"
                    }
                }
                if (remaining.decrementAndGet() <= 0) {
                    if (anyFailure.get()) {
                        complete(false, "failed", failureDetail)
                    } else {
                        complete(true, "sent", "Sent from host phone SIM")
                    }
                }
            }
        }

        try {
            val filter = IntentFilter(action)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                registerReceiver(receiver, filter, Context.RECEIVER_NOT_EXPORTED)
            } else {
                @Suppress("DEPRECATION")
                registerReceiver(receiver, filter)
            }

            val flags = PendingIntent.FLAG_UPDATE_CURRENT or
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) PendingIntent.FLAG_IMMUTABLE else 0

            val sentIntents = ArrayList<PendingIntent>(parts.size)
            for (i in parts.indices) {
                val intent = Intent(action).setPackage(packageName)
                sentIntents.add(
                    PendingIntent.getBroadcast(
                        applicationContext,
                        reqId * 100 + i,
                        intent,
                        flags,
                    )
                )
            }

            smsManager.sendMultipartTextMessage(phone, null, parts, sentIntents, null)

            // Guard against a stalled modem never firing the sent PendingIntent.
            mainHandler.postDelayed({
                if (!finished.get()) {
                    complete(false, "failed", "Timed out waiting for phone SMS confirmation")
                }
            }, 12000L)
        } catch (e: SecurityException) {
            complete(false, "failed", "SMS permission denied by OS")
        } catch (e: Exception) {
            complete(false, "failed", e.message ?: "Failed to hand off SMS to Android")
        }
    }

    // ---------- Local Network / DNS / Hotspot Discovery ----------
    private data class InterfaceInfo(
        val ip: String,
        val prefixLength: Int,
        val broadcast: String?,
        val gatewayGuess: String?,
    )

    private fun getActiveInterfaces(): List<InterfaceInfo> {
        val list = mutableListOf<InterfaceInfo>()
        try {
            val interfaces = NetworkInterface.getNetworkInterfaces() ?: return list
            for (nif in Collections.list(interfaces)) {
                if (!nif.isUp || nif.isLoopback) continue
                for (ia in nif.interfaceAddresses) {
                    val addr = ia.address
                    if (addr is Inet4Address && !addr.isLoopbackAddress && !addr.isLinkLocalAddress) {
                        val ip = addr.hostAddress ?: continue
                        val parts = ip.split(".")
                        val gw = if (parts.size == 4) "${parts[0]}.${parts[1]}.${parts[2]}.1" else null
                        list.add(
                            InterfaceInfo(
                                ip = ip,
                                prefixLength = ia.networkPrefixLength.toInt(),
                                broadcast = ia.broadcast?.hostAddress,
                                gatewayGuess = gw,
                            )
                        )
                    }
                }
            }
        } catch (_: Exception) {
        }
        return list
    }

    private fun collectLocalSubnets(): List<Map<String, Any?>> =
        getActiveInterfaces().map {
            mapOf(
                "ip" to it.ip,
                "prefix" to it.prefixLength,
                "broadcast" to it.broadcast,
                "gateway" to it.gatewayGuess,
            )
        }

    private fun discoverBackend(
        httpPort: Int,
        discoveryPort: Int,
        hostname: String,
        timeoutMs: Int,
        result: MethodChannel.Result,
    ) {
        ioExecutor.execute {
            val foundUrls = Collections.synchronizedSet(LinkedHashSet<String>())
            val interfaces = getActiveInterfaces()
            val wifiManager = applicationContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager
            val multicastLock = try {
                wifiManager?.createMulticastLock("kavach_discovery")?.apply {
                    setReferenceCounted(false)
                    acquire()
                }
            } catch (_: Exception) {
                null
            }

            // 1. Android NsdManager (_kavach._tcp.)
            val nsdManager = getSystemService(Context.NSD_SERVICE) as? NsdManager
            var discoveryListener: NsdManager.DiscoveryListener? = null
            if (nsdManager != null) {
                val resolving = ConcurrentHashMap.newKeySet<String>()
                discoveryListener = object : NsdManager.DiscoveryListener {
                    override fun onDiscoveryStarted(regType: String) {}
                    override fun onServiceFound(service: NsdServiceInfo) {
                        if (service.serviceType?.contains("_kavach._tcp") != true) return
                        if (!resolving.add(service.serviceName)) return
                        try {
                            @Suppress("DEPRECATION")
                            nsdManager.resolveService(service, object : NsdManager.ResolveListener {
                                override fun onResolveFailed(si: NsdServiceInfo, errorCode: Int) {}
                                override fun onServiceResolved(si: NsdServiceInfo) {
                                    @Suppress("DEPRECATION")
                                    val host = si.host?.hostAddress ?: return
                                    val port = if (si.port > 0) si.port else httpPort
                                    foundUrls.add("http://$host:$port")
                                }
                            })
                        } catch (_: Exception) {
                        }
                    }

                    override fun onServiceLost(service: NsdServiceInfo) {}
                    override fun onDiscoveryStopped(serviceType: String) {}
                    override fun onStartDiscoveryFailed(serviceType: String, errorCode: Int) {}
                    override fun onStopDiscoveryFailed(serviceType: String, errorCode: Int) {}
                }
                try {
                    nsdManager.discoverServices("_kavach._tcp.", NsdManager.PROTOCOL_DNS_SD, discoveryListener)
                } catch (_: Exception) {
                    discoveryListener = null
                }
            }

            // 2. UDP broadcast discovery (works on Wi-Fi AND mobile hotspot ap0/swlan0!)
            val udpThread = Thread {
                try {
                    DatagramSocket().use { sock ->
                        sock.broadcast = true
                        sock.soTimeout = timeoutMs.coerceIn(400, 3000)
                        val probe = "KAVACH_DISCOVER".toByteArray(Charsets.UTF_8)
                        val targets = LinkedHashSet<String>()
                        targets.add("255.255.255.255")
                        for (iface in interfaces) {
                            iface.broadcast?.let { targets.add(it) }
                            iface.gatewayGuess?.let { targets.add(it) }
                        }
                        for (target in targets) {
                            try {
                                val addr = InetAddress.getByName(target)
                                sock.send(DatagramPacket(probe, probe.size, addr, discoveryPort))
                            } catch (_: Exception) {
                            }
                        }

                        val deadline = System.currentTimeMillis() + timeoutMs
                        val buf = ByteArray(1024)
                        while (System.currentTimeMillis() < deadline) {
                            val remaining = (deadline - System.currentTimeMillis()).toInt().coerceAtLeast(100)
                            sock.soTimeout = remaining
                            val pkt = DatagramPacket(buf, buf.size)
                            sock.receive(pkt)
                            val body = String(pkt.data, 0, pkt.length, Charsets.UTF_8)
                            val json = JSONObject(body)
                            if (json.optString("service") == "kavach") {
                                val port = json.optInt("port", httpPort)
                                val senderIp = pkt.address?.hostAddress
                                val payloadIp = json.optString("ip", "")
                                if (!senderIp.isNullOrBlank()) foundUrls.add("http://$senderIp:$port")
                                if (payloadIp.isNotBlank()) foundUrls.add("http://$payloadIp:$port")
                            }
                        }
                    }
                } catch (_: Exception) {
                }
            }
            udpThread.start()

            // 3. Direct mDNS A-record query for <hostname> (e.g. kavach.local)
            val mdnsThread = Thread {
                try {
                    DatagramSocket().use { sock ->
                        sock.soTimeout = timeoutMs.coerceIn(400, 3000)
                        val query = buildMdnsAQuery(hostname)
                        val mdnsGroup = InetAddress.getByName("224.0.0.251")
                        sock.send(DatagramPacket(query, query.size, mdnsGroup, 5353))

                        val deadline = System.currentTimeMillis() + timeoutMs
                        val buf = ByteArray(2048)
                        while (System.currentTimeMillis() < deadline) {
                            val remaining = (deadline - System.currentTimeMillis()).toInt().coerceAtLeast(100)
                            sock.soTimeout = remaining
                            val pkt = DatagramPacket(buf, buf.size)
                            sock.receive(pkt)
                            val ips = parseDnsARecords(pkt.data, pkt.length)
                            for (ip in ips) {
                                foundUrls.add("http://$ip:$httpPort")
                            }
                            if (ips.isNotEmpty()) break
                        }
                    }
                } catch (_: Exception) {
                }
            }
            mdnsThread.start()

            try {
                udpThread.join(timeoutMs.toLong() + 150)
                mdnsThread.join(150)
            } catch (_: InterruptedException) {
            } finally {
                if (nsdManager != null && discoveryListener != null) {
                    try {
                        nsdManager.stopServiceDiscovery(discoveryListener)
                    } catch (_: Exception) {
                    }
                }
                try {
                    if (multicastLock?.isHeld == true) multicastLock.release()
                } catch (_: Exception) {
                }
            }

            // Include gateway guesses as lower-priority candidates (useful when laptop hosts hotspot).
            for (iface in interfaces) {
                iface.gatewayGuess?.let { foundUrls.add("http://$it:$httpPort") }
            }

            val payload = mapOf(
                "urls" to foundUrls.toList(),
                "subnets" to interfaces.map {
                    mapOf(
                        "ip" to it.ip,
                        "prefix" to it.prefixLength,
                        "broadcast" to it.broadcast,
                        "gateway" to it.gatewayGuess,
                    )
                },
            )
            mainHandler.post { result.success(payload) }
        }
    }

    private fun buildMdnsAQuery(hostname: String): ByteArray {
        val out = ByteArrayOutputStream()
        // Header: txId=0x4B56, flags=0, qdcount=1, an=0, ns=0, ar=0
        out.write(byteArrayOf(0x4B, 0x56, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00))
        for (label in hostname.trim('.').split('.')) {
            if (label.isEmpty()) continue
            val bytes = label.toByteArray(Charsets.UTF_8)
            out.write(bytes.size)
            out.write(bytes)
        }
        out.write(0x00)
        // QTYPE = A (1), QCLASS = IN + unicast-response bit (0x8001)
        out.write(byteArrayOf(0x00, 0x01, 0x80.toByte(), 0x01))
        return out.toByteArray()
    }

    private fun parseDnsARecords(data: ByteArray, length: Int): List<String> {
        val ips = mutableListOf<String>()
        if (length < 12) return ips
        val flags = ((data[2].toInt() and 0xFF) shl 8) or (data[3].toInt() and 0xFF)
        if ((flags and 0x8000) == 0) return ips // Not a response
        val qdCount = ((data[4].toInt() and 0xFF) shl 8) or (data[5].toInt() and 0xFF)
        val anCount = ((data[6].toInt() and 0xFF) shl 8) or (data[7].toInt() and 0xFF)
        val arCount = ((data[10].toInt() and 0xFF) shl 8) or (data[11].toInt() and 0xFF)

        var offset = 12
        fun skipName(): Boolean {
            var steps = 0
            while (offset < length && steps++ < 128) {
                val len = data[offset].toInt() and 0xFF
                if (len == 0) {
                    offset += 1
                    return true
                }
                if ((len and 0xC0) == 0xC0) {
                    offset += 2
                    return offset <= length
                }
                offset += 1 + len
            }
            return false
        }

        for (i in 0 until qdCount) {
            if (!skipName() || offset + 4 > length) return ips
            offset += 4
        }
        val totalRr = anCount + arCount
        for (i in 0 until totalRr) {
            if (!skipName() || offset + 10 > length) return ips
            val rtype = ((data[offset].toInt() and 0xFF) shl 8) or (data[offset + 1].toInt() and 0xFF)
            val rdLength = ((data[offset + 8].toInt() and 0xFF) shl 8) or (data[offset + 9].toInt() and 0xFF)
            offset += 10
            if (offset + rdLength > length) return ips
            if (rtype == 1 && rdLength == 4) {
                val b0 = data[offset].toInt() and 0xFF
                val b1 = data[offset + 1].toInt() and 0xFF
                val b2 = data[offset + 2].toInt() and 0xFF
                val b3 = data[offset + 3].toInt() and 0xFF
                ips.add("$b0.$b1.$b2.$b3")
            }
            offset += rdLength
        }
        return ips
    }

    override fun onDestroy() {
        stopRinging()
        ioExecutor.shutdownNow()
        super.onDestroy()
    }
}
