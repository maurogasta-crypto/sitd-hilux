package uy.gasta.sitd_hilux

import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.hardware.usb.UsbManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import com.hoho.android.usbserial.driver.UsbSerialDriver
import com.hoho.android.usbserial.driver.UsbSerialPort
import com.hoho.android.usbserial.driver.UsbSerialProber
import com.hoho.android.usbserial.util.SerialInputOutputManager
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

/**
 * El cable USB con la placa (`sitd-61`). Sólo pasa bytes: qué se dice por el
 * cable lo decide Dart (`lib/features/ecu/`), que es donde hay banco de pruebas.
 *
 * `abrir` contesta «abierto», «nada» (no hay placa), «permiso» (no lo dieron) o
 * el error. Lo que llega de la placa sale por el canal `usb_bytes`, y ese canal
 * termina cuando la desenchufan.
 */
class PuertoUsb(private val contexto: Context, mensajero: BinaryMessenger) {
    private val pedidoDePermiso = "uy.gasta.sitd_hilux.USB"
    private val principal = Handler(Looper.getMainLooper())

    // Uno solo: lo que se escribe tiene que salir en el orden en que se pidió.
    private val hilo = Executors.newSingleThreadExecutor()
    private var sumidero: EventChannel.EventSink? = null
    private var puerto: UsbSerialPort? = null
    private var lector: SerialInputOutputManager? = null
    private var esperando: BroadcastReceiver? = null

    init {
        EventChannel(mensajero, "uy.gasta.sitd_hilux/usb_bytes").setStreamHandler(
            object : EventChannel.StreamHandler {
                override fun onListen(argumentos: Any?, s: EventChannel.EventSink?) { sumidero = s }
                override fun onCancel(argumentos: Any?) { sumidero = null }
            })
        MethodChannel(mensajero, "uy.gasta.sitd_hilux/usb").setMethodCallHandler { llamada, r ->
            when (llamada.method) {
                "abrir" -> abrir(r)
                "escribir" -> {
                    val datos = llamada.arguments as ByteArray
                    enElHilo(r) { it.write(datos, 2000) }
                }
                "lineas" -> {
                    val dtr = llamada.argument<Boolean>("dtr") == true
                    val rts = llamada.argument<Boolean>("rts") == true
                    enElHilo(r) { it.dtr = dtr; it.rts = rts }
                }
                "cerrar" -> { cerrar(); r.success(null) }
                else -> r.notImplemented()
            }
        }
    }

    private fun enElHilo(r: MethodChannel.Result, que: (UsbSerialPort) -> Unit) {
        val p = puerto
        if (p == null) { r.error("cerrado", "la placa no está abierta", null); return }
        hilo.execute {
            try {
                que(p)
                principal.post { r.success(null) }
            } catch (e: Exception) {
                principal.post { r.error("usb", e.message ?: e.javaClass.simpleName, null) }
            }
        }
    }

    private fun abrir(r: MethodChannel.Result) {
        try {
            cerrar()
            val usb = contexto.getSystemService(Context.USB_SERVICE) as UsbManager
            val placa = UsbSerialProber.getDefaultProber().findAllDrivers(usb).firstOrNull()
            if (placa == null) { r.success("nada"); return }
            if (usb.hasPermission(placa.device)) { r.success(abrirCon(usb, placa)); return }
            val receptor = object : BroadcastReceiver() {
                override fun onReceive(c: Context?, i: Intent?) {
                    dejarDeEsperar()
                    r.success(if (usb.hasPermission(placa.device)) abrirCon(usb, placa) else "permiso")
                }
            }
            val filtro = IntentFilter(pedidoDePermiso)
            if (Build.VERSION.SDK_INT >= 33) {
                contexto.registerReceiver(receptor, filtro, Context.RECEIVER_NOT_EXPORTED)
            } else {
                contexto.registerReceiver(receptor, filtro)
            }
            esperando = receptor
            // Android completa este aviso con la respuesta, por eso es MUTABLE;
            // con el paquete puesto sólo puede llegar a esta aplicación.
            val banderas = if (Build.VERSION.SDK_INT >= 31) PendingIntent.FLAG_MUTABLE else 0
            usb.requestPermission(placa.device, PendingIntent.getBroadcast(
                contexto, 0, Intent(pedidoDePermiso).setPackage(contexto.packageName), banderas))
        } catch (e: Exception) {
            dejarDeEsperar()
            r.success(e.message ?: e.javaClass.simpleName)
        }
    }

    private fun abrirCon(usb: UsbManager, placa: UsbSerialDriver): String {
        val p = placa.ports[0]
        return try {
            val conexion = usb.openDevice(placa.device) ?: return "el sistema no la soltó"
            p.open(conexion)
            p.setParameters(115200, 8, UsbSerialPort.STOPBITS_1, UsbSerialPort.PARITY_NONE)
            // En reposo las dos: si no, la placa queda reiniciada o en modo de carga.
            p.dtr = false
            p.rts = false
            puerto = p
            lector = SerialInputOutputManager(p, object : SerialInputOutputManager.Listener {
                override fun onNewData(datos: ByteArray) {
                    principal.post { if (puerto === p) sumidero?.success(datos) }
                }
                override fun onRunError(e: Exception) {
                    principal.post { if (puerto === p) { cerrar(); sumidero?.endOfStream() } }
                }
            }).apply { start() }
            "abierto"
        } catch (e: Exception) {
            try { p.close() } catch (e2: Exception) { }
            e.message ?: e.javaClass.simpleName
        }
    }

    private fun dejarDeEsperar() {
        try { esperando?.let { contexto.unregisterReceiver(it) } } catch (e: Exception) { }
        esperando = null
    }

    fun cerrar() {
        dejarDeEsperar()
        lector?.listener = null
        lector?.stop()
        lector = null
        try { puerto?.close() } catch (e: Exception) { }
        puerto = null
    }
}
