# SITD-Hilux

Telemetría, odometría y diagnóstico mecánico de una **Toyota Hilux 3.0
(1KD-FTV)**. Aplicación Android que mide distancia por GPS, lleva el
combustible y detecta anomalías por vibración y sonido. **Mide siempre sin
conexión**; sube reportes cuando hay señal.

> **La documentación vive en el repositorio privado
> `maurogasta-crypto/documentacion`, carpeta `hilux/`** (desde el 29-dic-2026).
> Acá queda sólo lo que hace falta para instalar la aplicación y para trabajar
> en el código: este repositorio es público. El porqué está en
> `PROTOCOLO-PRIVACIDAD` de `datos-taller`.

## Instalar en el teléfono

Desde el navegador del teléfono, no desde la aplicación de GitHub:

1. Entrar a
   [releases/tag/ultimo](https://github.com/maurogasta-crypto/sitd-hilux/releases/tag/ultimo)
   y tocar `sitd-hilux.apk`, que es el único archivo que hay.
2. Al abrir lo descargado, Android dice que no puede instalar apps desconocidas
   de esa fuente. En ese mismo cartel: **Ajustes → Permitir desde esta fuente →
   Atrás**. Es una sola vez.
3. **En Xiaomi hay dos pasos más**, y los dos asustan sin motivo: aparece
   «Analizando la app…» y después un cartel de que no es de confianza →
   **Instalar de todos modos**. Si insiste, en **Seguridad → Ajustes → Analizar
   apps antes de instalar** se apaga mientras se instala.

Desconfía porque el APK está firmado con la clave de depuración, no con una de
Play Store. Es la nuestra: la compila el workflow de este repositorio.

**En el release hay un solo archivo y siempre se llama igual: `sitd-hilux.apk`.**
El rastro de cada tanda está en el *artifact* numerado de cada corrida, en la
pestaña **Actions**.

## Sellos de versión

| Archivo | Sello | Dónde |
|---|---|---|
| Aplicación | `sitd-68` | `lib/core/version.dart` |
| Programa de la placa | `placa-3` | `placa/src/main.cpp` |
| La placa desde la laptop (respaldo) | `laptop-1` | `placa/laptop/hilux.py` |
| Esquema de la base | `13` | `lib/core/db/esquema.dart` |

Ante una discrepancia entre esta tabla y el sello escrito adentro del archivo,
**manda el archivo**: esta tabla se copia a mano y se desactualiza en silencio.

**El esquema se toca agregando migraciones abajo, nunca editando una
publicada.** Una base vieja corre las que le faltan al abrir.

## Verificación previa

Es lo mismo que corre el workflow. Si no pasan limpias, no se sube:

```
flutter analyze --fatal-infos --fatal-warnings
dart format --output=none --set-exit-if-changed .
flutter test
```

Esas tres **no cubren la compilación nativa** (Kotlin, versiones de plugins):
eso se cierra mirando el `build.gradle` del paquete en `~/.pub-cache`.

## Requisitos de desarrollo

Flutter, JDK 17 y el SDK de Android. `minSdk` es **29** (Android 10), porque el
teléfono de destino es un Redmi Note 9 y no el de desarrollo.

## Dónde está lo demás

| Qué | Dónde |
|---|---|
| Mapa de archivos, cómo se usa, respaldos, nube, calibración | `hilux/README-APP.md` del privado |
| La ciencia de la medición | `hilux/MEDICION.md` |
| La placa ESP32 y el control crucero | `hilux/PLACA-FASE-1.md`, `hilux/CRUCERO.md`, `hilux/ETAPAS-Y-CAMBIOS.md` |
| Historia de cada tanda y el porqué de cada regla | `hilux/HISTORIA.md` |
| La clave de firma en Termux | `hilux/PUESTA-A-PUNTO.md` |
| Las reglas de este repositorio | `CLAUDE.md`, acá |
