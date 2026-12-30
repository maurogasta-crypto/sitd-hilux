package uy.gasta.sitd_hilux

import android.annotation.SuppressLint
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothGatt
import android.bluetooth.BluetoothGattCallback
import android.bluetooth.BluetoothGattCharacteristic
import android.bluetooth.BluetoothGattDescriptor
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothProfile
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.util.UUID

/**
 * La placa por Bluetooth (`sitd-67`). Sólo pasa bytes, igual que `PuertoUsb`:
 * qué se dice lo decide Dart.
 *
 * No busca aparatos: la dirección la dice la placa por el cable al vincular, y
 * queda guardada en este teléfono. Por eso no pide el permiso de buscar ni el
 * de ubicación.
 *
 * `abrir` y `vincular` contestan «abierto» o por qué no: «sin vincular»,
 * «apagado», «permiso», «lejos», «olvidada» (la placa ya no conoce a este
 * teléfono), «clave» (no se puso, o mal) u «otra» (no es nuestra placa).
 */
@SuppressLint("MissingPermission") // Lo pide Dart antes; si falta, se ataja el SecurityException.
class PuertoBle(private val contexto: Context, mensajero: BinaryMessenger) {
    private val servicio = UUID.fromString("7d1a0001-5b0e-4c57-9f3a-48494c555831")
    private val entra = UUID.fromString("7d1a0002-5b0e-4c57-9f3a-48494c555831")
    private val sale = UUID.fromString("7d1a0003-5b0e-4c57-9f3a-48494c555831")
    private val avisos = UUID.fromString("00002902-0000-1000-8000-00805f9b34fb")

    private val principal = Handler(Looper.getMainLooper())
    private val guardado = contexto.getSharedPreferences("placa", Context.MODE_PRIVATE)
    private var sumidero: EventChannel.EventSink? = null

    private var gatt: BluetoothGatt? = null
    private var direccion = ""
    private var nueva = false
    private var intentos = 0
    private var llego = false
    private var abierta = false
    private var mtu = 23
    private var espera: MethodChannel.Result? = null
    private var receptor: BroadcastReceiver? = null
    private val cola = ArrayDeque<Pair<ByteArray, MethodChannel.Result?>>()
    private var escribiendo = false
    private val seAcabo = Runnable { fallar(if (nueva && llego) "clave" else "lejos") }

    private val adaptador: BluetoothAdapter?
        get() = (contexto.getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager)?.adapter

    init {
        EventChannel(mensajero, "uy.gasta.sitd_hilux/ble_bytes").setStreamHandler(
            object : EventChannel.StreamHandler {
                override fun onListen(argumentos: Any?, s: EventChannel.EventSink?) { sumidero = s }
                override fun onCancel(argumentos: Any?) { sumidero = null }
            })
        MethodChannel(mensajero, "uy.gasta.sitd_hilux/ble").setMethodCallHandler { llamada, r ->
            when (llamada.method) {
                "vinculada" -> r.success(guardado.getString("direccion", null) != null)
                "abrir" -> {
                    val d = guardado.getString("direccion", null)
                    if (d == null) r.success("sin vincular") else empezar(d, false, r)
                }
                "vincular" -> empezar(llamada.arguments as String, true, r)
                "escribir" -> escribir(llamada.arguments as ByteArray, r)
                "cerrar" -> { cerrar(); r.success(null) }
                else -> r.notImplemented()
            }
        }
    }

    private fun empezar(d: String, vincular: Boolean, r: MethodChannel.Result) {
        cerrar()
        val a = adaptador
        if (a == null || !a.isEnabled) { r.success("apagado"); return }
        espera = r
        direccion = d.uppercase()
        nueva = vincular
        intentos = 0
        llego = false
        // Al vincular hay que darle tiempo a la persona de escribir la clave.
        principal.postDelayed(seAcabo, if (vincular) 100_000 else 20_000)
        cuidado {
            val aparato = a.getRemoteDevice(direccion)
            if (vincular) escucharVinculo()
            if (vincular && aparato.bondState == BluetoothDevice.BOND_BONDED) {
                // Un vínculo viejo: la placa se cargó de nuevo y ya no lo tiene.
                // Al terminar de olvidarlo, sigue `escucharVinculo`. Android no
                // lo ofrece a las aplicaciones; si no deja, se dice.
                val dejo = try {
                    aparato.javaClass.getMethod("removeBond").invoke(aparato) == true
                } catch (e: Exception) { false }
                if (!dejo) fallar("olvidada")
            } else {
                conectar()
            }
        }
    }

    /** Todo lo que toca el Bluetooth: sin el permiso tira, y eso se dice. */
    private fun cuidado(que: () -> Unit) {
        try { que() } catch (e: SecurityException) {
            fallar("permiso")
        } catch (e: Exception) {
            fallar(e.message ?: e.javaClass.simpleName)
        }
    }

    private fun conectar() {
        intentos++
        gatt = adaptador?.getRemoteDevice(direccion)
            ?.connectGatt(contexto, false, oyente, BluetoothDevice.TRANSPORT_LE)
    }

    private fun escucharVinculo() {
        val oye = object : BroadcastReceiver() {
            override fun onReceive(c: Context?, i: Intent?) {
                @Suppress("DEPRECATION")
                val cual = i?.getParcelableExtra<BluetoothDevice>(BluetoothDevice.EXTRA_DEVICE)
                if (cual?.address != direccion || espera == null) return
                val antes = i.getIntExtra(BluetoothDevice.EXTRA_PREVIOUS_BOND_STATE, -1)
                when (i.getIntExtra(BluetoothDevice.EXTRA_BOND_STATE, -1)) {
                    BluetoothDevice.BOND_BONDED -> cuidado { gatt?.requestMtu(247) }
                    BluetoothDevice.BOND_NONE ->
                        if (antes == BluetoothDevice.BOND_BONDING) fallar("clave")
                        else cuidado { if (gatt == null) conectar() }
                }
            }
        }
        val filtro = IntentFilter(BluetoothDevice.ACTION_BOND_STATE_CHANGED)
        // Lo manda el sistema: por eso puede venir de afuera.
        if (Build.VERSION.SDK_INT >= 33) {
            contexto.registerReceiver(oye, filtro, Context.RECEIVER_EXPORTED)
        } else {
            contexto.registerReceiver(oye, filtro)
        }
        receptor = oye
    }

    private val oyente = object : BluetoothGattCallback() {
        private fun aca(g: BluetoothGatt, que: () -> Unit) {
            principal.post { if (gatt === g) cuidado(que) }
        }

        override fun onConnectionStateChange(g: BluetoothGatt, estado: Int, nuevo: Int) = aca(g) {
            if (nuevo == BluetoothProfile.STATE_CONNECTED) {
                llego = true
                if (nueva && g.device.bondState != BluetoothDevice.BOND_BONDED) {
                    if (g.device.bondState == BluetoothDevice.BOND_NONE && !g.device.createBond()) fallar("clave")
                } else {
                    g.requestMtu(247)
                }
            } else if (nuevo == BluetoothProfile.STATE_DISCONNECTED) {
                val vinculada = g.device.bondState == BluetoothDevice.BOND_BONDED
                g.close()
                gatt = null
                when {
                    abierta -> { cerrar(); sumidero?.endOfStream() }
                    espera == null -> {}
                    nueva && llego && !vinculada -> fallar("clave")
                    // Conectar a la primera falla seguido, y no quiere decir nada.
                    intentos < 3 -> principal.postDelayed({
                        if (espera != null && gatt == null) cuidado { conectar() }
                    }, 600)
                    else -> fallar(if (llego) "olvidada" else "lejos")
                }
            }
        }

        override fun onMtuChanged(g: BluetoothGatt, m: Int, estado: Int) = aca(g) {
            if (estado == BluetoothGatt.GATT_SUCCESS) mtu = m
            if (!abierta) g.discoverServices()
        }

        override fun onServicesDiscovered(g: BluetoothGatt, estado: Int) = aca(g) {
            val c = g.getService(servicio)?.getCharacteristic(sale)
            val d = c?.getDescriptor(avisos)
            if (c == null || d == null) {
                fallar("otra")
            } else {
                g.setCharacteristicNotification(c, true)
                if (Build.VERSION.SDK_INT >= 33) {
                    g.writeDescriptor(d, BluetoothGattDescriptor.ENABLE_NOTIFICATION_VALUE)
                } else {
                    @Suppress("DEPRECATION")
                    d.value = BluetoothGattDescriptor.ENABLE_NOTIFICATION_VALUE
                    @Suppress("DEPRECATION")
                    g.writeDescriptor(d)
                }
            }
        }

        // Leer pide la clave: es lo que comprueba que la placa nos conoce.
        override fun onDescriptorWrite(g: BluetoothGatt, d: BluetoothGattDescriptor, estado: Int) = aca(g) {
            g.readCharacteristic(d.characteristic)
        }

        @Deprecated("Android 12 y anteriores")
        override fun onCharacteristicRead(g: BluetoothGatt, c: BluetoothGattCharacteristic, estado: Int) =
            leida(g, estado)

        override fun onCharacteristicRead(g: BluetoothGatt, c: BluetoothGattCharacteristic, v: ByteArray, estado: Int) =
            leida(g, estado)

        private fun leida(g: BluetoothGatt, estado: Int) = aca(g) {
            if (estado != BluetoothGatt.GATT_SUCCESS) {
                fallar("olvidada")
            } else if (!abierta) {
                abierta = true
                guardado.edit().putString("direccion", direccion).apply()
                contestar("abierto")
            }
        }

        @Deprecated("Android 12 y anteriores")
        override fun onCharacteristicChanged(g: BluetoothGatt, c: BluetoothGattCharacteristic) {
            // Desde Android 13 llega por la otra: acá serían dos veces.
            @Suppress("DEPRECATION")
            if (Build.VERSION.SDK_INT < 33) c.value?.clone()?.let { v -> aca(g) { sumidero?.success(v) } }
        }

        override fun onCharacteristicChanged(g: BluetoothGatt, c: BluetoothGattCharacteristic, v: ByteArray) =
            aca(g) { sumidero?.success(v) }

        override fun onCharacteristicWrite(g: BluetoothGatt, c: BluetoothGattCharacteristic, estado: Int) = aca(g) {
            escribiendo = false
            val r = cola.removeFirstOrNull()?.second
            if (estado == BluetoothGatt.GATT_SUCCESS) r?.success(null)
            else r?.error("ble", "la placa no lo recibió ($estado)", null)
            siguiente()
        }
    }

    private fun escribir(datos: ByteArray, r: MethodChannel.Result) {
        if (!abierta) { r.error("cerrado", "la placa no está conectada", null); return }
        val pedazos = datos.toList().chunked(mtu - 3)
        if (pedazos.isEmpty()) { r.success(null); return }
        // Contesta recién cuando salió el último.
        pedazos.forEachIndexed { i, p ->
            cola.addLast(p.toByteArray() to if (i == pedazos.size - 1) r else null)
        }
        siguiente()
    }

    /** De a uno: Android descarta lo que se escribe antes de que termine lo anterior. */
    private fun siguiente() {
        val g = gatt ?: return
        if (escribiendo) return
        val (datos, r) = cola.firstOrNull() ?: return
        val c = g.getService(servicio)?.getCharacteristic(entra)
        val salio = try {
            if (c == null) false
            else if (Build.VERSION.SDK_INT >= 33) {
                g.writeCharacteristic(c, datos, BluetoothGattCharacteristic.WRITE_TYPE_DEFAULT) == 0
            } else {
                @Suppress("DEPRECATION")
                c.value = datos
                @Suppress("DEPRECATION")
                g.writeCharacteristic(c)
            }
        } catch (e: Exception) { false }
        if (salio) {
            escribiendo = true
        } else {
            cola.removeFirst()
            r?.error("ble", "no salió", null)
            siguiente()
        }
    }

    private fun contestar(que: String) {
        principal.removeCallbacks(seAcabo)
        dejarDeEscuchar()
        val r = espera
        espera = null
        r?.success(que)
    }

    private fun fallar(porQue: String) {
        if (espera == null) return
        contestar(porQue)
        cerrar()
    }

    private fun dejarDeEscuchar() {
        try { receptor?.let { contexto.unregisterReceiver(it) } } catch (e: Exception) { }
        receptor = null
    }

    fun cerrar() {
        principal.removeCallbacks(seAcabo)
        dejarDeEscuchar()
        espera?.success("cerrado")
        espera = null
        abierta = false
        escribiendo = false
        mtu = 23
        while (true) (cola.removeFirstOrNull() ?: break).second?.error("cerrado", "se cortó", null)
        try { gatt?.disconnect(); gatt?.close() } catch (e: Exception) { }
        gatt = null
    }
}
