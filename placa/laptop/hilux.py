#!/usr/bin/env python3
"""La placa de la Hilux desde la laptop: cargarla, preguntarle a la ECU y ver
los cuatro inyectores. Se abre con hilux.sh. Sello: laptop-1.

Sólo manda C, P, S y V (ver ../src/main.cpp): la placa no sabe hacer otra cosa
que leer. Todo lo que contesta queda escrito en ~/hilux/, crudo.
"""
import datetime
import os
import re
import subprocess
import sys
import time
import urllib.request

import serial
from serial.tools import list_ports

PROGRAMA = ("https://github.com/maurogasta-crypto/sitd-hilux/releases/"
            "download/placa/placa.bin")
CARPETA = os.path.expanduser("~/hilux")
CP210X = 0x10C4   # el chip USB del ESP32 de la foto
CH340 = 0x1A86    # el de Roli: a ése no se le carga esto

# Igual que lib/features/ecu/bloques.dart (lo compara test/ecu_test.dart).
ESCALA, CERO = 0.15625, 0x40
CORRECCION = {"21AD": 17, "019C": 0}
RPM = {"21AD": "210C", "019C": "010C"}
TOPE = 3.0        # mm3, el límite del manual a ralentí y en caliente


class Falla(Exception):
    pass


def elegir_puerto(puertos=None):
    todos = [p for p in (puertos if puertos is not None else list_ports.comports())
             if p.vid]
    if not todos:
        raise Falla("No veo la placa. Probá con otro cable USB (muchos sólo "
                    "cargan) o con otro puerto de la laptop.\nSi sigue igual:  "
                    "sudo apt remove brltty")
    buenos = [p for p in todos if p.vid == CP210X]
    if len(buenos) == 1:
        return buenos[0].device
    otros = buenos or [p for p in todos if p.vid != CH340]
    if not otros:
        raise Falla("Lo que está enchufado parece Roli, no la placa de la "
                    "Hilux. Desenchufalo y enchufá la otra.")
    if len(otros) > 1:
        raise Falla("Hay más de un aparato enchufado por USB. Dejá sólo la placa.")
    return otros[0].device


def abrir(puerto):
    s = serial.serial_for_url(puerto, do_not_open=True)
    s.baudrate, s.timeout = 115200, 0.2
    # Sin esto, abrir el puerto puede dejar la placa en pausa.
    s.dtr = s.rts = False
    try:
        s.open()
    except serial.SerialException as e:
        if "ermission" in str(e):
            raise Falla("La laptop no deja usar el puerto. Corré:  sudo usermod "
                        "-aG dialout $USER\ny después reiniciá.")
        raise Falla(f"No pude abrir el puerto. Cerrá el Arduino IDE.\n({e})")
    return s


def renglones(s, segundos):
    """Los renglones que llegan, hasta que pasen [segundos] sin ninguno."""
    junto, desde = b"", time.time()
    while time.time() - desde < segundos:
        junto += s.read(s.in_waiting or 1)
        while b"\n" in junto:
            uno, junto = junto.split(b"\n", 1)
            desde = time.time()
            yield uno.decode("ascii", "replace").strip()


def mandar(s, orden):
    s.write((orden + "\n").encode())


def pedir(s, orden, empieza, segundos):
    mandar(s, orden)
    for r in renglones(s, segundos):
        if r[:1] in empieza and not r.startswith("#"):
            return r
    return None


def saludar_placa(s):
    for _ in range(8):
        v = pedir(s, "V", "V", 1)
        if v:
            return v[2:]
    raise Falla("La placa está enchufada pero no contesta. ¿Le cargaste el "
                "programa? (opción 1)")


def correcciones(pedido, respuesta):
    """Los cuatro números, o None si la respuesta no alcanza."""
    if not respuesta or not respuesta.startswith("R "):
        return None
    datos = bytes.fromhex(respuesta[2:])[2:]
    i = CORRECCION[pedido]
    cuatro = datos[i:i + 4]
    if len(cuatro) < 4:
        return None
    return [(b - CERO) * ESCALA for b in cuatro], list(cuatro)


def resumen(texto):
    """Qué pasó en un recorrido (S), en criollo."""
    if any(" lista. " in r for r in texto):
        return ("La placa se reinició sola en el medio. Suele ser el cable USB "
                "o el puerto: cambialo y probá de nuevo.")
    if "C 0" in texto:
        eco = any(re.search(r"saludo.*nada \w\w", r) for r in texto)
        return ("La ECU no contestó ninguno de los seis saludos. " +
                ("La placa se escucha a sí misma: el chip y sus cables están "
                 "bien. Falta mirar el contacto, la masa y el pin 7."
                 if eco else
                 "Y la placa no se escucha ni a sí misma: hay un cable mal "
                 "entre el ESP32 y el chip, o al chip le faltan los 12 V."))
    n = next((r[2:] for r in texto if r.startswith("C ")), None)
    if n is None:
        return "La placa dejó de contestar en el medio. Probá de nuevo."
    sale = [f"¡Contestó la ECU! Con el saludo {n}."]
    for i, r in enumerate(texto[:-1]):
        if r[2:] in CORRECCION and r.startswith("P "):
            c = correcciones(r[2:], texto[i + 1])
            if c:
                sale.append(f"Inyectores ({r[2:]}): " + pintar(c[0]) +
                            "   crudo " + " ".join(f"{b:02X}" for b in c[1]))
                if all(abs(b - 0x80) <= 20 for b in c[1]):
                    sale.append("OJO: con el motor apagado esto tendría que "
                                "andar cerca de cero. La escala es otra: no "
                                "uses estos números todavía.")
    if len(sale) == 1 and any("dice que no" in r for r in texto):
        sale.append("Contesta, pero a esos pedidos les dice que no. En el "
                    "archivo está lo que la ECU sí tiene.")
    elif len(sale) == 1:
        sale.append("Los inyectores no salieron con los pedidos conocidos: "
                    "está en el archivo lo que la ECU sí tiene.")
    return "\n".join(sale)


def pintar(cuatro):
    return "  ".join(f"{i}: {v:+.1f}{' (!)' if abs(v) > TOPE else ''}"
                     for i, v in enumerate(cuatro, 1))


def archivo(que):
    os.makedirs(CARPETA, exist_ok=True)
    return os.path.join(CARPETA,
                        f"{datetime.datetime.now():%Y-%m-%d-%H%M%S}-{que}.txt")


def cargar(puerto):
    os.makedirs(CARPETA, exist_ok=True)
    guardado = os.path.join(CARPETA, "placa.bin")
    print("Bajando el programa...")
    try:
        with urllib.request.urlopen(PROGRAMA, timeout=30) as r:
            datos = r.read()
        with open(guardado, "wb") as f:
            f.write(datos)
    except OSError as e:
        if not os.path.exists(guardado):
            raise Falla(f"No pude bajar el programa: hace falta internet.\n({e})")
        print("Sin internet: uso el que bajé la última vez.")
    print("Cargando. Tarda menos de un minuto, no desenchufes nada.")
    if subprocess.call([sys.executable, "-m", "esptool", "--chip", "esp32",
                        "--port", puerto, "--baud", "460800",
                        "write-flash", "0x0", guardado]):
        raise Falla("No se cargó. Probá de nuevo manteniendo apretado el botón "
                    "BOOT de la placa hasta que empiecen a subir los números.")
    time.sleep(2)
    with abrir(puerto) as s:
        print(f"\nListo. La placa tiene {saludar_placa(s)}.")


def preguntar(puerto):
    texto, donde = [], archivo("ecu")
    with abrir(puerto) as s, open(donde, "w") as f:
        saludar_placa(s)
        print("Contacto puesto y motor apagado. Tarda uno o dos minutos.\n")
        mandar(s, "S")
        for r in renglones(s, 30):
            print("  " + r)
            f.write(r + "\n")
            f.flush()
            texto.append(r)
            if r == "# fin" or r.startswith("# No contesto"):
                break
        dicho = resumen(texto)
        f.write("\n".join("# " + x for x in dicho.split("\n")) + "\n")
    print(f"\n{dicho}\n\nQuedó en {donde}. Ese archivo es el que me mandás.")


def en_vivo(puerto):
    donde = archivo("inyectores")
    with abrir(puerto) as s, open(donde, "w") as f:
        saludar_placa(s)
        print("Buscando a la ECU...")
        c = pedir(s, "C", "C", 30)
        if c in (None, "C 0"):
            raise Falla("La ECU no contestó. Probá la opción 2, que cuenta por qué.")
        pedido = next((p for p in CORRECCION
                       if correcciones(p, pedir(s, "P " + p, "RNX", 8))), None)
        if not pedido:
            raise Falla("La ECU contesta, pero no con los pedidos conocidos. "
                        "Mandame lo que da la opción 2.")
        print("Para terminar: Ctrl + C. Lo que pase de 3,0 sale con (!). Vale a "
              "ralentí, con el motor caliente y sin aire.\n")
        mudo = 0
        try:
            while mudo < 5:
                r = pedir(s, "P " + pedido, "RNX", 8)
                v = pedir(s, "P " + RPM[pedido], "RNX", 8)
                f.write(f"{datetime.datetime.now():%H:%M:%S} {pedido} {r} | "
                        f"{RPM[pedido]} {v}\n")
                f.flush()
                cuatro = correcciones(pedido, r)
                if not cuatro:
                    mudo += 1
                    continue
                mudo = 0
                b = bytes.fromhex(v[2:])[2:] if v and v[0] == "R" else b""
                vueltas = f"{(b[0] << 8 | b[1]) / 4:5.0f} RPM" if len(b) > 1 else ""
                print(f"{pintar(cuatro[0])}   {vueltas}", flush=True)
            print("La ECU dejó de contestar.")
        except KeyboardInterrupt:
            print()
    print(f"Quedó en {donde}.")


OPCIONES = {"1": cargar, "2": preguntar, "3": en_vivo}


def main():
    elegida = sys.argv[1] if len(sys.argv) > 1 else ""
    if elegida not in OPCIONES:
        print("La placa de la Hilux\n\n"
              "  1  Cargarle el programa (en la mesa, sin la camioneta)\n"
              "  2  Preguntarle a la ECU (contacto puesto, motor apagado)\n"
              "  3  Ver los cuatro inyectores en vivo\n")
        elegida = input("Número y Enter: ").strip()
    if elegida not in OPCIONES:
        return
    try:
        OPCIONES[elegida](os.environ.get("HILUX_PUERTO") or elegir_puerto())
    except Falla as e:
        print(f"\n{e}")
        sys.exit(1)
    except serial.SerialException:
        print("\nSe cortó el cable USB. Enchufalo y empezá de nuevo.")
        sys.exit(1)


if __name__ == "__main__":
    main()
