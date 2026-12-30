// El Bluetooth de la placa: otro camino para los mismos renglones del cable.
#pragma once
#include <Arduino.h>

namespace radio {

void empezar();

// Los renglones que llegan por Bluetooth, byte a byte. -1 si no hay nada.
int leer();

// Corta al que se conecta y no se identifica. Se llama en cada vuelta.
void cuidar();

// Abre la ventana para vincular un teléfono y dice la clave por `cable`.
void vincular(Print& cable);

// Por donde se le contesta al teléfono.
Print& salida();

}  // namespace radio
