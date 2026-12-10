package com.axid.control

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.graphics.BitmapFactory
import android.graphics.Color
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.LinkProperties
import android.os.Build
import android.os.Handler
import android.os.HandlerThread
import android.os.IBinder
import android.os.Looper
import android.widget.Toast
import androidx.core.app.NotificationCompat
import okhttp3.Call
import okhttp3.Callback
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import org.json.JSONObject
import java.io.IOException
import java.net.DatagramPacket
import java.net.DatagramSocket
import java.net.Inet4Address
import java.net.InetAddress
import java.net.URLEncoder
import java.security.MessageDigest
import java.security.SecureRandom
import java.util.UUID
import java.util.concurrent.TimeUnit
import javax.crypto.Cipher
import javax.crypto.Mac
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec

/**
 * Servicio en primer plano: escucha al PC (Wi-Fi y Supabase, cifrado), muestra avisos con botones,
 * manda órdenes desde avisos, ajustes rápidos y widget, copia el portapapeles del PC
 * y, en «modo despertador», enciende el PC cuando se lo pide el otro móvil desde fuera.
 */
class ControlService : Service() {

    companion object {
        const val PREFS = "control_service"
        private const val CH_STATUS = "estado"
        private const val CH_ALERTS = "avisos"
        private const val CH_POWER = "pc"
        private const val CH_SECURITY = "seguridad"
        private const val ONGOING_ID = 1
        private const val ACTION_CMD = "com.axid.control.CMD"
        @Volatile var running = false

        fun prefs(ctx: Context) = ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

        fun saveConfig(ctx: Context, a: Map<String, Any?>) {
            prefs(ctx).edit().apply {
                putString("name", a["name"] as? String ?: "PC")
                putString("hosts", a["hosts"] as? String ?: "")
                putInt("port", (a["port"] as? Number)?.toInt() ?: 47800)
                putString("id", a["id"] as? String ?: "")
                putString("key", a["key"] as? String ?: "")
                putString("su", a["su"] as? String ?: "")
                putString("sk", a["sk"] as? String ?: "")
                putString("mac", a["mac"] as? String ?: "")
                putString("bcast", a["bcast"] as? String ?: "")
                (a["clip"] as? Boolean)?.let { putBoolean("clip", it) }
                (a["relay"] as? Boolean)?.let { putBoolean("relay", it) }
                for (k in listOf("presence", "leaveLock", "leaveArm", "arriveDisarm", "arriveWake", "arriveWakePc")) {
                    (a[k] as? Boolean)?.let { putBoolean(k, it) }
                }
                // Solo queda encendido en segundo plano si la persona lo activa en Ajustes.
                putBoolean("enabled", a["background"] as? Boolean ?: false)
                apply()
            }
        }

        fun start(ctx: Context) {
            val i = Intent(ctx, ControlService::class.java)
            try {
                if (Build.VERSION.SDK_INT >= 26) ctx.startForegroundService(i) else ctx.startService(i)
            } catch (_: Exception) {
            }
        }

        fun stop(ctx: Context) {
            prefs(ctx).edit().putBoolean("enabled", false).apply()
            ctx.stopService(Intent(ctx, ControlService::class.java))
        }

        /** Intent que manda una orden al PC (lo usan avisos, ajustes rápidos y widget). */
        fun commandIntent(ctx: Context, cmd: String, args: JSONObject = JSONObject(), label: String = ""): Intent =
            Intent(ctx, ControlService::class.java).setAction(ACTION_CMD)
                .putExtra("cmd", cmd).putExtra("args", args.toString()).putExtra("label", label)

        fun commandPending(ctx: Context, code: Int, cmd: String, args: JSONObject = JSONObject(), label: String = ""): PendingIntent {
            val i = commandIntent(ctx, cmd, args, label)
            return if (Build.VERSION.SDK_INT >= 26) {
                PendingIntent.getForegroundService(ctx, code, i, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
            } else {
                PendingIntent.getService(ctx, code, i, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
            }
        }

        fun sendCommand(ctx: Context, cmd: String, args: JSONObject = JSONObject(), label: String = "") {
            val i = commandIntent(ctx, cmd, args, label)
            try {
                if (Build.VERSION.SDK_INT >= 26) ctx.startForegroundService(i) else ctx.startService(i)
            } catch (_: Exception) {
            }
        }

        fun power(action: String) = JSONObject().put("action", action)
    }

    private lateinit var thread: HandlerThread
    private lateinit var h: Handler
    private val main = Handler(Looper.getMainLooper())
    private val http = OkHttpClient.Builder()
        .connectTimeout(4, TimeUnit.SECONDS)
        .readTimeout(0, TimeUnit.SECONDS)
        .pingInterval(25, TimeUnit.SECONDS)
        .build()
    private val rnd = SecureRandom()

    private var name = "PC"
    private var hosts = listOf<String>()
    private var port = 47800
    private var pairId = ""
    private var key = ByteArray(0)
    private var encKey = ByteArray(0)
    private var su = ""
    private var sk = ""

    private var lan: WebSocket? = null
    private var lanOpen = false
    private var lanHost: String? = null
    private var remote: WebSocket? = null
    private var remoteJoined = false
    private var remoteWait = 2L
    private var ref = 0

    private var lastStatus = 0L
    private var pcOnline = false
    private var expectOff = false
    private var awakeSince = 0L
    private var lastOngoingUpdate = 0L
    private val seen = LinkedHashSet<String>()
    private var notifId = 100
    private var configured = false

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        running = true
        createChannels()
        val n = ongoing("Conectando con tu PC…")
        if (Build.VERSION.SDK_INT >= 34) {
            startForeground(ONGOING_ID, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE)
        } else {
            startForeground(ONGOING_ID, n)
        }
        thread = HandlerThread("control").apply { start() }
        h = Handler(thread.looper)
        try {
            getSystemService(ConnectivityManager::class.java).registerDefaultNetworkCallback(netCallback, h)
        } catch (_: Exception) {
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_CMD) {
            val cmd = intent.getStringExtra("cmd") ?: return START_STICKY
            val args = try { JSONObject(intent.getStringExtra("args") ?: "{}") } catch (_: Exception) { JSONObject() }
            val label = intent.getStringExtra("label") ?: ""
            intent.getIntExtra("dismiss", 0).takeIf { it != 0 }?.let {
                getSystemService(NotificationManager::class.java).cancel(it)
            }
            if (!prefs(this).getBoolean("enabled", false)) {
                // Sin segundo plano: se manda la orden una vez y el servicio se cierra solo.
                h.post { oneShot(cmd, args, label, startId) }
                return START_NOT_STICKY
            }
            h.post {
                if (!configured) reload()
                // Tras reiniciar el servicio la conexión tarda un momento: se espera un poco si hace falta.
                h.postDelayed({ send(cmd, args, label) }, if (lanOpen || remoteJoined) 0 else 2500)
            }
            return START_STICKY
        }
        if (!prefs(this).getBoolean("enabled", false)) {
            stopSelf(startId)
            return START_NOT_STICKY
        }
        h.post { reload() }
        return START_STICKY
    }

    /** Manda una orden sin quedarse conectado: primero por Wi-Fi y, si no, por Internet (si está configurado). */
    private fun oneShot(cmd: String, args: JSONObject, label: String, startId: Int) {
        val p = prefs(this)
        if (p.getString("id", "").isNullOrEmpty()) {
            toast("Abre control y empareja tu PC primero")
            stopSelf(startId)
            return
        }
        name = p.getString("name", "PC") ?: "PC"
        hosts = (p.getString("hosts", "") ?: "").split(",").filter { it.isNotBlank() }
        port = p.getInt("port", 47800)
        pairId = p.getString("id", "") ?: ""
        key = android.util.Base64.decode(p.getString("key", "") ?: "", android.util.Base64.DEFAULT)
        encKey = MessageDigest.getInstance("SHA-256").digest("control-cifrado".toByteArray() + key)
        su = p.getString("su", "") ?: ""
        sk = p.getString("sk", "") ?: ""
        updateOngoing("Enviando a $name…")

        val id = UUID.randomUUID().toString().replace("-", "")
        val sealedMsg = seal(JSONObject().put("id", id).put("t", "req").put("c", cmd).put("a", args))
        val quick = http.newBuilder().connectTimeout(2, TimeUnit.SECONDS).readTimeout(8, TimeUnit.SECONDS).build()
        var done = false
        for (host in hosts) {
            try {
                val req = Request.Builder().url("http://$host:$port/api")
                    .post(sealedMsg.toRequestBody("application/json".toMediaType())).build()
                quick.newCall(req).execute().use { r ->
                    if (r.isSuccessful) {
                        pending[id] = label
                        onSealed(r.body?.string() ?: "")
                        done = true
                    }
                }
            } catch (_: Exception) {
            }
            if (done) break
        }
        if (!done && su.isNotEmpty() && sk.isNotEmpty()) {
            try {
                val msg = JSONObject().put("messages", org.json.JSONArray().put(
                    JSONObject().put("topic", "control-$pairId").put("event", "m")
                        .put("payload", JSONObject().put("e", encrypt(sealedMsg)).put("f", "phone"))
                ))
                val req = Request.Builder().url("${su.trimEnd('/')}/realtime/v1/api/broadcast")
                    .header("apikey", sk).header("Authorization", "Bearer $sk")
                    .post(msg.toString().toRequestBody("application/json".toMediaType())).build()
                quick.newCall(req).execute().use { r ->
                    if (r.isSuccessful) {
                        toast("Enviado a $name por Internet")
                        done = true
                    }
                }
            } catch (_: Exception) {
            }
        }
        if (!done) toast("No llego al PC. ¿Está encendido y con control abierto?")
        h.postDelayed({ stopSelf(startId) }, 1500)
    }

    override fun onDestroy() {
        running = false
        try { getSystemService(ConnectivityManager::class.java).unregisterNetworkCallback(netCallback) } catch (_: Exception) {}
        h.removeCallbacksAndMessages(null)
        try { lan?.close(1000, null) } catch (_: Exception) {}
        try { remote?.close(1000, null) } catch (_: Exception) {}
        thread.quitSafely()
        super.onDestroy()
    }

    // ── Configuración ───────────────────────────────────────────
    private fun reload() {
        val p = prefs(this)
        if (!p.getBoolean("enabled", false) || p.getString("id", "").isNullOrEmpty()) {
            stopSelf()
            return
        }
        name = p.getString("name", "PC") ?: "PC"
        hosts = (p.getString("hosts", "") ?: "").split(",").filter { it.isNotBlank() }
        port = p.getInt("port", 47800)
        pairId = p.getString("id", "") ?: ""
        key = android.util.Base64.decode(p.getString("key", "") ?: "", android.util.Base64.DEFAULT)
        encKey = MessageDigest.getInstance("SHA-256").digest("control-cifrado".toByteArray() + key)
        su = p.getString("su", "") ?: ""
        sk = p.getString("sk", "") ?: ""

        try { lan?.close(1000, null) } catch (_: Exception) {}
        try { remote?.close(1000, null) } catch (_: Exception) {}
        lan = null; lanOpen = false; lanHost = null
        remote = null; remoteJoined = false
        h.removeCallbacksAndMessages(null)
        configured = true

        connectRemote()
        h.post(lanLoop)
        h.postDelayed(watchdog, 30_000)
        if (isRelay()) updateOngoing("Modo despertador: listo para encender $name")
        h.postDelayed({ schedulePresence() }, 3_000)
    }

    private fun isRelay() = prefs(this).getBoolean("relay", false)

    // ── Wi-Fi de casa ───────────────────────────────────────────
    private var hostIndex = 0
    private val lanLoop: Runnable = object : Runnable {
        override fun run() {
            if (!lanOpen && hosts.isNotEmpty()) {
                val host = hosts[hostIndex % hosts.size]
                hostIndex++
                val ts = System.currentTimeMillis().toString()
                val sig = sign("events:$ts")
                val req = Request.Builder().url("ws://$host:$port/events?ts=$ts&sig=$sig").build()
                lan = http.newWebSocket(req, object : WebSocketListener() {
                    override fun onOpen(webSocket: WebSocket, response: Response) {
                        h.post { lanOpen = true; lanHost = host }
                    }
                    override fun onMessage(webSocket: WebSocket, text: String) {
                        h.post { onSealed(text) }
                    }
                    override fun onClosed(webSocket: WebSocket, code: Int, reason: String) {
                        h.post { if (lan === webSocket) { lanOpen = false; lanHost = null } }
                    }
                    override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) {
                        h.post { if (lan === webSocket) { lanOpen = false; lanHost = null } }
                    }
                })
            }
            h.postDelayed(this, if (lanOpen) 30_000 else 20_000)
        }
    }

    // ── Supabase (fuera de casa) ────────────────────────────────
    private val topic get() = "realtime:control-$pairId"

    private fun connectRemote() {
        if (!su.startsWith("https://") || sk.length < 20) return
        val base = su.trimEnd('/').replaceFirst("https://", "wss://")
        val url = "$base/realtime/v1/websocket?apikey=${URLEncoder.encode(sk, "UTF-8")}&vsn=1.0.0"
        remote = http.newWebSocket(Request.Builder().url(url).build(), object : WebSocketListener() {
            override fun onOpen(webSocket: WebSocket, response: Response) {
                val cfg = JSONObject()
                    .put("broadcast", JSONObject().put("self", false).put("ack", false))
                    .put("presence", JSONObject().put("key", ""))
                    .put("private", false)
                webSocket.send(
                    JSONObject().put("topic", topic).put("event", "phx_join")
                        .put("payload", JSONObject().put("config", cfg))
                        .put("ref", (++ref).toString()).put("join_ref", "1").toString()
                )
                h.postDelayed(beat, 25_000)
            }

            override fun onMessage(webSocket: WebSocket, text: String) {
                h.post { onRemote(text) }
            }

            override fun onClosed(webSocket: WebSocket, code: Int, reason: String) = retry(webSocket)
            override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) = retry(webSocket)
        })
    }

    private val beat: Runnable = object : Runnable {
        override fun run() {
            val ws = remote ?: return
            ws.send(JSONObject().put("topic", "phoenix").put("event", "heartbeat").put("payload", JSONObject()).put("ref", (++ref).toString()).toString())
            h.postDelayed(this, 25_000)
        }
    }

    private fun retry(ws: WebSocket) {
        h.post {
            if (remote !== ws) return@post
            remote = null
            remoteJoined = false
            h.removeCallbacks(beat)
            h.postDelayed({ connectRemote() }, remoteWait * 1000)
            remoteWait = (remoteWait * 2).coerceAtMost(60)
        }
    }

    private fun broadcast(payload: JSONObject) {
        remote?.send(
            JSONObject().put("topic", topic).put("event", "broadcast")
                .put("payload", JSONObject().put("type", "broadcast").put("event", "m").put("payload", payload))
                .put("ref", (++ref).toString()).toString()
        )
    }

    private fun onRemote(text: String) {
        try {
            val m = JSONObject(text)
            val ev = m.optString("event")
            if (ev == "phx_reply" && m.optString("topic") == topic) {
                if (m.optJSONObject("payload")?.optString("status") == "ok") {
                    remoteJoined = true
                    remoteWait = 2
                }
                return
            }
            if (ev == "phx_error" || ev == "phx_close") {
                remote?.cancel()
                return
            }
            if (ev != "broadcast") return
            val inner = m.optJSONObject("payload") ?: return
            if (inner.optString("event") != "m") return
            val p = inner.optJSONObject("payload") ?: return
            val from = p.optString("f")
            val raw = if (p.has("e")) decrypt(p.optString("e")) else p.optString("d", null)
            if (raw == null) return
            when (from) {
                "pc" -> onSealed(raw)
                "phone" -> if (isRelay()) onRelayRequest(raw)
            }
        } catch (_: Exception) {
        }
    }

    // ── Cifrado y firma (igual que el PC) ───────────────────────
    private fun sign(text: String): String {
        val mac = Mac.getInstance("HmacSHA256")
        mac.init(SecretKeySpec(key, "HmacSHA256"))
        return mac.doFinal(text.toByteArray(Charsets.UTF_8)).joinToString("") { "%02x".format(it) }
    }

    private fun encrypt(text: String): String {
        val nonce = ByteArray(12).also { rnd.nextBytes(it) }
        val c = Cipher.getInstance("AES/GCM/NoPadding")
        c.init(Cipher.ENCRYPT_MODE, SecretKeySpec(encKey, "AES"), GCMParameterSpec(128, nonce))
        val out = c.doFinal(text.toByteArray(Charsets.UTF_8)) // texto cifrado + etiqueta
        return android.util.Base64.encodeToString(nonce + out, android.util.Base64.NO_WRAP)
    }

    private fun decrypt(b64: String): String? = try {
        val all = android.util.Base64.decode(b64, android.util.Base64.DEFAULT)
        val c = Cipher.getInstance("AES/GCM/NoPadding")
        c.init(Cipher.DECRYPT_MODE, SecretKeySpec(encKey, "AES"), GCMParameterSpec(128, all, 0, 12))
        String(c.doFinal(all, 12, all.size - 12), Charsets.UTF_8)
    } catch (_: Exception) {
        null
    }

    private fun seal(body: JSONObject): String {
        body.put("ts", System.currentTimeMillis())
        if (!body.has("id")) body.put("id", UUID.randomUUID().toString().replace("-", ""))
        val b = body.toString()
        return JSONObject().put("b", b).put("s", sign(b)).toString()
    }

    private fun open(raw: String): JSONObject? = try {
        val env = JSONObject(raw)
        val b = env.getString("b")
        if (!MessageDigest.isEqual(sign(b).toByteArray(), env.getString("s").lowercase().toByteArray())) null
        else JSONObject(b).takeIf { Math.abs(System.currentTimeMillis() - it.optLong("ts")) <= 5 * 60_000 }
    } catch (_: Exception) {
        null
    }

    private fun onSealed(raw: String) {
        val body = open(raw) ?: return
        val t = body.optString("t")
        if (t == "res") {
            onResponse(body)
            return
        }
        if (t != "evt") return
        val id = body.optString("id")
        if (!seen.add(id)) return // llegó por Wi-Fi y por Internet
        if (seen.size > 300) seen.remove(seen.first())
        val a = body.optJSONObject("a")
        when (body.optString("c")) {
            "status" -> onStatus(a)
            "notify" -> if (a != null) onNotify(a)
            "clip" -> a?.optString("text")?.let { onClip(it) }
        }
    }

    // ── Órdenes desde avisos, ajustes rápidos y widget ──────────
    private val pending = HashMap<String, String>() // id → texto para el usuario

    private val callbacks = HashMap<String, (JSONObject?) -> Unit>()

    /** Orden automática (sin avisos en pantalla); la respuesta llega a [cb] (null si no hay respuesta). */
    private fun ask(cmd: String, args: JSONObject, cb: (JSONObject?) -> Unit) {
        val id = UUID.randomUUID().toString().replace("-", "")
        val sealedMsg = seal(JSONObject().put("id", id).put("t", "req").put("c", cmd).put("a", args))
        callbacks[id] = cb
        h.postDelayed({ callbacks.remove(id)?.invoke(null) }, 20_000)
        val host = lanHost
        if (lanOpen && host != null) {
            val req = Request.Builder().url("http://$host:$port/api")
                .post(sealedMsg.toRequestBody("application/json".toMediaType())).build()
            http.newCall(req).enqueue(object : Callback {
                override fun onFailure(call: Call, e: IOException) {
                    h.post { callbacks.remove(id)?.invoke(null) }
                }
                override fun onResponse(call: Call, response: Response) {
                    val text = response.body?.string() ?: ""
                    h.post { onSealed(text) }
                }
            })
        } else if (remoteJoined) {
            broadcast(JSONObject().put("e", encrypt(sealedMsg)).put("f", "phone"))
        } else {
            h.post { callbacks.remove(id)?.invoke(null) }
        }
    }

    private fun send(cmd: String, args: JSONObject, label: String) {
        val id = UUID.randomUUID().toString().replace("-", "")
        val sealedMsg = seal(JSONObject().put("id", id).put("t", "req").put("c", cmd).put("a", args))
        if (label.isNotEmpty()) pending[id] = label
        val host = lanHost
        if (lanOpen && host != null) {
            val req = Request.Builder().url("http://$host:$port/api")
                .post(sealedMsg.toRequestBody("application/json".toMediaType())).build()
            http.newCall(req).enqueue(object : Callback {
                override fun onFailure(call: Call, e: IOException) {
                    h.post { pending.remove(id); toast("No llego al PC por Wi-Fi") }
                }
                override fun onResponse(call: Call, response: Response) {
                    val text = response.body?.string() ?: ""
                    h.post { onSealed(text) }
                }
            })
        } else if (remoteJoined) {
            broadcast(JSONObject().put("e", encrypt(sealedMsg)).put("f", "phone"))
            h.postDelayed({ if (pending.remove(id) != null) toast("El PC no responde") }, 15_000)
        } else {
            pending.remove(id)
            toast("Sin conexión con el PC")
        }
    }

    private fun onResponse(body: JSONObject) {
        callbacks.remove(body.optString("re"))?.let { it(body); return }
        val label = pending.remove(body.optString("re")) ?: return
        val err = body.optString("e", "")
        if (err.isNotEmpty()) {
            toast(err)
            return
        }
        val r = body.opt("r")
        toast(if (r is String && r.isNotBlank()) r else label)
        if (body.optString("c") == "power") {
            val action = r?.toString() ?: ""
            if (action.contains("apagará") || action.contains("reiniciará")) {
                // Aviso con «Cancelar» durante los 20 s de margen.
                val nid = notifId++
                val n = NotificationCompat.Builder(this, CH_POWER)
                    .setSmallIcon(R.drawable.ic_stat_control)
                    .setContentTitle(action)
                    .setContentText("Toca «Cancelar» si te has equivocado.")
                    .setColor(Color.rgb(0xFF, 0x3B, 0x4E))
                    .setTimeoutAfter(25_000)
                    .setAutoCancel(true)
                    .addAction(0, "Cancelar", commandPending(this, 900 + nid, "power", power("cancel"), "Cancelado").also { })
                    .build()
                try { getSystemService(NotificationManager::class.java).notify(nid, n) } catch (_: SecurityException) {}
            }
        }
    }

    private fun toast(text: String) = main.post { Toast.makeText(applicationContext, text, Toast.LENGTH_SHORT).show() }

    // ── Portapapeles del PC → móvil ─────────────────────────────
    private fun onClip(text: String) {
        if (!prefs(this).getBoolean("clip", true)) return
        main.post {
            try {
                val cm = getSystemService(ClipboardManager::class.java)
                cm.setPrimaryClip(ClipData.newPlainText("PC", text))
            } catch (_: Exception) {
            }
        }
    }

    // ── Modo despertador (móvil que se queda en casa) ───────────
    private fun onRelayRequest(raw: String) {
        val body = open(raw) ?: return
        if (body.optString("t") != "req" || body.optString("c") != "wake") return
        val mac = prefs(this).getString("mac", "") ?: ""
        val sent = sendMagic(mac, prefs(this).getString("bcast", "") ?: "")
        val res = JSONObject().put("t", "res").put("re", body.optString("id")).put("c", "wake")
        if (sent > 0) res.put("r", "El móvil de casa ha mandado la señal para encender $name.") else res.put("e", "El móvil de casa no sabe la dirección del PC.")
        broadcast(JSONObject().put("e", encrypt(seal(res))).put("f", "relay"))
        show("Encendiendo $name", "Lo ha pedido tu otro móvil desde fuera de casa.", CH_POWER, "power")
    }

    private fun sendMagic(mac: String, bcast: String): Int {
        val parts = mac.split(':', '-').filter { it.isNotBlank() }
        if (parts.size != 6) return 0
        val macBytes = parts.map { it.toInt(16).toByte() }.toByteArray()
        val packet = ByteArray(6) { 0xFF.toByte() } + ByteArray(16 * 6) { macBytes[it % 6] }
        var sent = 0
        try {
            DatagramSocket().use { s ->
                s.broadcast = true
                val targets = mutableSetOf("255.255.255.255")
                if (bcast.isNotBlank()) targets.add(bcast)
                targets.addAll(hosts)
                repeat(3) {
                    for (t in targets) for (p in intArrayOf(9, 7)) {
                        try {
                            s.send(DatagramPacket(packet, packet.size, InetAddress.getByName(t), p)); sent++
                        } catch (_: Exception) {
                        }
                    }
                    Thread.sleep(150)
                }
            }
        } catch (_: Exception) {
        }
        return sent
    }

    // ── Estado y avisos ─────────────────────────────────────────
    private fun onStatus(a: JSONObject?) {
        lastStatus = System.currentTimeMillis()
        expectOff = false
        val wasOnline = pcOnline
        pcOnline = true
        if (a != null) {
            awakeSince = a.optLong("awakeSince", awakeSince)
            name = a.optString("name", name)
            val mac = a.optString("mac", "")
            if (mac.isNotEmpty()) prefs(this).edit().putString("mac", mac).putString("bcast", a.optString("bcast", "")).apply()
        }
        if (!wasOnline || lastStatus - lastOngoingUpdate > 60_000) updateOngoing()
    }

    private var intruderNid = 0

    private fun onNotify(a: JSONObject) {
        val kind = a.optString("kind", "info")
        val title = a.optString("title", "control")
        val body = a.optString("body", "")
        if (kind == "intruder") {
            showIntruder(title, body, a.optString("eid", ""))
            return
        }
        if (kind == "power") {
            val off = title.contains("apag", true) || title.contains("suspend", true) || title.contains("cerrando", true)
            if (off) {
                expectOff = true
                pcOnline = false
                updateOngoing(if (title.contains("suspend", true)) "$name está suspendido" else "$name está apagado")
            } else {
                lastStatus = System.currentTimeMillis()
                pcOnline = true
                updateOngoing()
            }
        }
        show(title, body, if (kind == "power") CH_POWER else CH_ALERTS, kind)
    }

    /** Si el PC deja de mandar su estado sin avisar de que se apaga, se avisa una vez. */
    private val watchdog: Runnable = object : Runnable {
        override fun run() {
            val connected = lanOpen || remoteJoined
            val silent = System.currentTimeMillis() - lastStatus > 100_000
            if (pcOnline && silent && connected) {
                pcOnline = false
                updateOngoing("Sin noticias de $name")
                if (!expectOff) show("Se ha perdido la conexión con $name", "Puede haberse apagado de golpe, colgado o quedado sin Internet.", CH_ALERTS, "error")
            }
            h.postDelayed(this, 30_000)
        }
    }

    // ── Notificaciones ──────────────────────────────────────────
    private fun createChannels() {
        val nm = getSystemService(NotificationManager::class.java)
        nm.createNotificationChannel(NotificationChannel(CH_STATUS, "Estado del PC", NotificationManager.IMPORTANCE_MIN).apply {
            description = "Notificación fija que mantiene los avisos funcionando."
            setShowBadge(false)
        })
        nm.createNotificationChannel(NotificationChannel(CH_ALERTS, "Descargas y tareas", NotificationManager.IMPORTANCE_HIGH).apply {
            description = "Cuando una descarga o tarea termina, se para o falla."
            enableLights(true)
            lightColor = Color.rgb(0x2F, 0x7B, 0xFF)
        })
        nm.createNotificationChannel(NotificationChannel(CH_POWER, "PC encendido o apagado", NotificationManager.IMPORTANCE_DEFAULT).apply {
            description = "Cuando el PC se enciende, se apaga o se suspende."
        })
        nm.createNotificationChannel(NotificationChannel(CH_SECURITY, "Alarma de intruso", NotificationManager.IMPORTANCE_HIGH).apply {
            description = "Cuando alguien usa tu PC con la alarma activada."
            enableVibration(true)
            vibrationPattern = longArrayOf(0, 500, 200, 500, 200, 800)
            enableLights(true)
            lightColor = Color.rgb(0xFF, 0x3B, 0x4E)
        })
    }

    private fun openApp(): PendingIntent {
        val i = Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        return PendingIntent.getActivity(this, 0, i, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
    }

    private fun ongoing(text: String): Notification =
        NotificationCompat.Builder(this, CH_STATUS)
            .setSmallIcon(R.drawable.ic_stat_control)
            .setContentTitle("control")
            .setContentText(text)
            .setColor(Color.rgb(0x2F, 0x7B, 0xFF))
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setSilent(true)
            .setContentIntent(openApp())
            .setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)
            .build()

    private fun updateOngoing(override: String? = null) {
        lastOngoingUpdate = System.currentTimeMillis()
        val text = override ?: if (pcOnline) {
            val mins = if (awakeSince > 0) (System.currentTimeMillis() - awakeSince) / 60_000 else -1
            when {
                mins < 0 -> "$name encendido"
                mins < 60 -> "$name encendido · lleva $mins min"
                mins < 60 * 24 -> "$name encendido · lleva ${mins / 60} h ${mins % 60} min"
                else -> "$name encendido · lleva ${mins / (60 * 24)} d ${(mins / 60) % 24} h"
            }
        } else "Esperando a $name"
        getSystemService(NotificationManager::class.java).notify(ONGOING_ID, ongoing(text))
        // Para el widget y los ajustes rápidos.
        prefs(this).edit().putBoolean("online", pcOnline).putString("statusText", text).putLong("statusAt", System.currentTimeMillis()).apply()
        ControlWidget.refresh(this)
    }

    private fun show(title: String, body: String, channel: String, kind: String) {
        val color = when (kind) {
            "done" -> Color.rgb(0x2F, 0xD3, 0x8C)
            "error" -> Color.rgb(0xFF, 0x3B, 0x4E)
            "warn" -> Color.rgb(0xFF, 0xB5, 0x47)
            else -> Color.rgb(0x2F, 0x7B, 0xFF)
        }
        val nid = notifId++
        val b = NotificationCompat.Builder(this, channel)
            .setSmallIcon(R.drawable.ic_stat_control)
            .setContentTitle(title)
            .setContentText(body)
            .setStyle(NotificationCompat.BigTextStyle().bigText(body))
            .setColor(color)
            .setAutoCancel(true)
            .setContentIntent(openApp())
            .setPriority(if (channel == CH_ALERTS) NotificationCompat.PRIORITY_HIGH else NotificationCompat.PRIORITY_DEFAULT)
            .setCategory(NotificationCompat.CATEGORY_STATUS)
        // Botones dentro del aviso: al terminar algo, apagar o suspender sin abrir la app.
        if (kind == "done") {
            b.addAction(0, "Apagar PC", dismissing(nid, "power", power("shutdown"), "Apagando el PC"))
            b.addAction(0, "Suspender", dismissing(nid, "power", power("sleep"), "Suspendiendo el PC"))
            b.addAction(0, "Bloquear", dismissing(nid, "power", power("lock"), "PC bloqueado"))
        } else if (kind == "warn" && title.contains("en 1 minuto")) {
            b.addAction(0, "Cancelar", dismissing(nid, "schedule.cancelall", JSONObject(), "Cancelado"))
        }
        try {
            getSystemService(NotificationManager::class.java).notify(nid, b.build())
        } catch (_: SecurityException) {
        }
    }

    /** Aviso de intruso: sale al momento y, cuando llegan, se le añade la foto de la webcam (o la captura). */
    private fun showIntruder(title: String, body: String, eid: String) {
        if (intruderNid == 0 || eid.isEmpty()) intruderNid = notifId++
        val nid = intruderNid
        fun build(pic: android.graphics.Bitmap?): Notification {
            val b = NotificationCompat.Builder(this, CH_SECURITY)
                .setSmallIcon(R.drawable.ic_stat_control)
                .setContentTitle(title)
                .setContentText(body)
                .setColor(Color.rgb(0xFF, 0x3B, 0x4E))
                .setPriority(NotificationCompat.PRIORITY_MAX)
                .setCategory(NotificationCompat.CATEGORY_ALARM)
                .setContentIntent(openApp())
                .setAutoCancel(true)
                .setOnlyAlertOnce(pic != null)
                .addAction(0, "Bloquear PC", dismissing(nid, "power", power("lock"), "PC bloqueado"))
                .addAction(0, "Apagar PC", dismissing(nid, "power", power("shutdown"), "Apagando el PC"))
                .addAction(0, "Desactivar alarma", dismissing(nid, "security.arm", JSONObject().put("on", false), "Alarma desactivada"))
            if (pic != null) {
                b.setLargeIcon(pic).setStyle(NotificationCompat.BigPictureStyle().bigPicture(pic).setSummaryText(body))
            } else {
                b.setStyle(NotificationCompat.BigTextStyle().bigText(body))
            }
            return b.build()
        }
        try { getSystemService(NotificationManager::class.java).notify(nid, build(null)) } catch (_: SecurityException) {}
        if (eid.isEmpty()) return
        // Pide la foto de la webcam; si no hay, la captura de pantalla.
        fun fetch(kind: String, next: (() -> Unit)?) {
            ask("security.image", JSONObject().put("id", eid).put("kind", kind)) { res ->
                val b64 = res?.optString("r", "") ?: ""
                if (b64.isNotEmpty() && res?.has("e") != true) {
                    try {
                        val bytes = android.util.Base64.decode(b64, android.util.Base64.DEFAULT)
                        val bmp = BitmapFactory.decodeByteArray(bytes, 0, bytes.size)
                        getSystemService(NotificationManager::class.java).notify(nid, build(bmp))
                    } catch (_: Exception) {
                    }
                } else next?.invoke()
            }
        }
        fetch("cam") { fetch("screen", null) }
        intruderNid = 0
    }

    // ── Llegar y salir de casa ──────────────────────────────────
    private var atHome: Boolean? = null
    private var awaySince = 0L
    private var pendingCheck: Runnable? = null

    private val netCallback = object : ConnectivityManager.NetworkCallback() {
        override fun onCapabilitiesChanged(network: Network, caps: NetworkCapabilities) = schedulePresence()
        override fun onLinkPropertiesChanged(network: Network, lp: LinkProperties) = schedulePresence()
        override fun onLost(network: Network) = schedulePresence()
    }

    /** ¿El móvil está en el Wi-Fi de casa? (Wi-Fi con una IP de la misma red que el PC). */
    private fun isHome(): Boolean {
        val cm = getSystemService(ConnectivityManager::class.java)
        val n = cm.activeNetwork ?: return false
        val caps = cm.getNetworkCapabilities(n) ?: return false
        if (!caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI)) return false
        val lp = cm.getLinkProperties(n) ?: return false
        val mine = lp.linkAddresses.mapNotNull { (it.address as? Inet4Address)?.hostAddress }
        return mine.any { ip -> hosts.any { h -> h.substringBeforeLast('.') == ip.substringBeforeLast('.') } }
    }

    private fun schedulePresence() {
        if (!configured || !prefs(this).getBoolean("presence", true) || isRelay()) return
        pendingCheck?.let { h.removeCallbacks(it) }
        val now = isHome()
        if (atHome == null) {
            atHome = now // primera vez: solo se apunta dónde estás
            if (!now) awaySince = System.currentTimeMillis()
            return
        }
        if (now == atHome) return
        // Llegar se confirma a los 10 s; irse a los 2 min (por si el Wi-Fi se corta un momento).
        val r = Runnable { confirmPresence(now) }
        pendingCheck = r
        h.postDelayed(r, if (now) 10_000 else 120_000)
    }

    private fun confirmPresence(expectHome: Boolean) {
        if (isHome() != expectHome || atHome == expectHome) return
        atHome = expectHome
        val p = prefs(this)
        if (!expectHome) {
            awaySince = System.currentTimeMillis()
            val args = JSONObject().put("state", "away").put("lock", p.getBoolean("leaveLock", true)).put("arm", p.getBoolean("leaveArm", true))
            sendPresence(args, "Has salido de casa")
        } else {
            val args = JSONObject().put("state", "home").put("disarm", p.getBoolean("arriveDisarm", true))
            // Solo avisa al PC (desactivar la alarma). Nunca enciende nada por su cuenta.
            h.postDelayed({ sendPresence(args, "Has llegado a casa 🏠") }, 8_000)
        }
    }

    private fun sendPresence(args: JSONObject, title: String, retry: Int = 2) {
        ask("presence", args) { res ->
            if (res == null) {
                if (retry > 0) h.postDelayed({ sendPresence(args, title, retry - 1) }, 20_000)
                return@ask
            }
            val r = res.optString("r", "")
            if (r.isNotEmpty() && r != "nada") show(title, r.replaceFirstChar { it.uppercase() } + ".", CH_POWER, "info")
        }
    }

    private fun dismissing(nid: Int, cmd: String, args: JSONObject, label: String): PendingIntent {
        val i = commandIntent(this, cmd, args, label).putExtra("dismiss", nid)
        val code = nid * 10 + cmd.hashCode() % 7 + args.toString().hashCode() % 5
        return if (Build.VERSION.SDK_INT >= 26) {
            PendingIntent.getForegroundService(this, code, i, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        } else {
            PendingIntent.getService(this, code, i, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        }
    }
}
