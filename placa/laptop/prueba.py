"""Banco de hilux.py, sin placa ni laptop:  python3 placa/laptop/prueba.py
(necesita pyserial, que ya viene con esptool)."""
from types import SimpleNamespace as P

import hilux as h

todo = 0


def ok(que, si):
    global todo
    todo += 1
    assert si, que
    print("  ok  " + que)


def falla(puertos):
    try:
        h.elegir_puerto(puertos)
    except h.Falla as e:
        return str(e)
    return ""


placa, roli = P(vid=h.CP210X, device="a"), P(vid=h.CH340, device="r")
otro = P(vid=0x0403, device="o")
interno = P(vid=None, device="ttyS0")
ok("elige la placa aunque Roli esté enchufado",
   h.elegir_puerto([roli, interno, placa]) == "a")
ok("a Roli solo no le carga nada", "Roli" in falla([roli]))
ok("sin nada, dice que cambie el cable", "cable" in falla([interno]))
ok("con dos placas no adivina", "más de un" in falla([placa, P(vid=h.CP210X, device="b")]))
ok("con otro chip USB también anda", h.elegir_puerto([otro]) == "o")

c = h.correcciones("019C", "R 419C48394140")
ok("la captura del Corolla", c[1] == [0x48, 0x39, 0x41, 0x40] and c[0][0] == 1.25)
ok("una respuesta corta no se inventa", h.correcciones("21AD", "R 61AD40") is None)
ok("un silencio no se inventa", h.correcciones("21AD", "N") is None)

hola = "# saludo 1 (9600 baudios, rapido, 13/F0): "
ok("se escucha sola: el chip está bien",
   "sí misma: el chip" in h.resumen([hola + "nada C0 81 13 F0 81 05", "C 0"]))
ok("ni se escucha: hay un cable mal",
   "cable mal" in h.resumen([hola + "nada", "C 0"]))
bien = [hola + "CONTESTO C0 81", "C 1", "P 019C"]
ok("dice los cuatro", "1: +1.2" in h.resumen(bien + ["R 419C48394140", "# fin"]))
ok("otra escala, avisa", "OJO" in h.resumen(bien + ["R 419C81807F82", "# fin"]))
ok("un «no» no es silencio",
   "les dice que no" in h.resumen(bien + ["# dice que no: 7F 01 12", "N", "# fin"]))
ok("cortado en el medio", "dejó de contestar" in h.resumen([hola + "nada"]))
ok("si se reinicia, lo dice",
   "reinició" in h.resumen(["# placa-2 lista. Se manda C, P 21AD, S o V"]))
ok("marca al que se pasa", "3: +3.6 (!)" in h.pintar([0, 0, 3.6, 0]))

fuente = open(h.__file__, encoding="utf-8").read()
ok("no manda nada que no sea C, P, S o V",
   'mandar(s, "S")' in fuente and "s.write" in fuente and fuente.count("s.write(") == 1)
print(f"\n  {todo} ok")
