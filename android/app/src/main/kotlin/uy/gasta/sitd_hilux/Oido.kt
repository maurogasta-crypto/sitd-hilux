package uy.gasta.sitd_hilux

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder

/**
 * El permiso de Android para seguir oyendo el motor con la aplicación atrás
 * (`sitd-68`). Sin un servicio de tipo «microphone», desde Android 11 el
 * sistema entrega silencio en cuanto la aplicación deja de verse.
 *
 * **No graba ni abre el micrófono**: eso lo hace `Microfono` (MainActivity), y
 * sólo cuando `servicio_audio.dart` lo pide. Éste es el cartel a la vista.
 *
 * Nunca puede tirar abajo el viaje: se arranca con `startService` y no con
 * `startForegroundService` —que mata la aplicación si Android después niega el
 * micrófono—, y si algo no sale contesta que no y se oye como antes, con la
 * aplicación a la vista. No se exporta, no revive solo y muere con la app.
 */
class Oido : Service() {
    override fun onBind(i: Intent?): IBinder? = null

    override fun onStartCommand(i: Intent?, banderas: Int, id: Int): Int {
        try {
            val gestor = getSystemService(NotificationManager::class.java)
            gestor.createNotificationChannel(
                NotificationChannel(CANAL, "Oír el motor", NotificationManager.IMPORTANCE_LOW))
            val abrir = PendingIntent.getActivity(this, 0, Intent(this, MainActivity::class.java),
                PendingIntent.FLAG_IMMUTABLE)
            val cartel = Notification.Builder(this, CANAL)
                .setSmallIcon(android.R.drawable.ic_btn_speak_now)
                .setContentTitle("Oye el motor durante el viaje")
                .setContentText("El micrófono se abre sólo andando. No se guarda el sonido, salvo que lo pidas.")
                .setContentIntent(abrir).setOngoing(true).build()
            if (Build.VERSION.SDK_INT >= 30) {
                startForeground(NUMERO, cartel, ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE)
            } else {
                startForeground(NUMERO, cartel)
            }
            puesto = true
        } catch (e: Exception) {
            puesto = false
            stopSelf()
        }
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        puesto = false
        super.onDestroy()
    }

    companion object {
        private const val CANAL = "oido"
        private const val NUMERO = 6801

        /** Si Android lo dejó en primer plano. */
        @Volatile var puesto = false
            private set

        fun sostener(c: Context) {
            if (puesto) return
            try { c.startService(Intent(c, Oido::class.java)) } catch (e: Exception) { }
        }

        fun soltar(c: Context) {
            try { c.stopService(Intent(c, Oido::class.java)) } catch (e: Exception) { }
        }
    }
}
