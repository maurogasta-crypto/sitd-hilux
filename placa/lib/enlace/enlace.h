// Lo del Bluetooth que se puede probar sin radio (`prueba/prueba.cpp`): juntar
// renglones, partirlos en paquetes y cuándo se puede vincular un teléfono.
#pragma once
#include <stddef.h>
#include <stdint.h>

namespace enlace {

// El servicio de la placa. Los mismos tres números están en `PuertoBle.kt`
// (los compara `test/placa_ble_test.dart`).
static const char* const SERVICIO = "7d1a0001-5b0e-4c57-9f3a-48494c555831";
static const char* const ENTRA = "7d1a0002-5b0e-4c57-9f3a-48494c555831";
static const char* const SALE = "7d1a0003-5b0e-4c57-9f3a-48494c555831";
static const char* const NOMBRE = "SITD placa";

// Un renglón que no entra se descarta entero: cortado podría ser otro pedido.
class Renglon {
 public:
  // Devuelve el renglón cuando se completa; si no, `nullptr`.
  char* sumar(char c) {
    if (c == '\n' || c == '\r') {
      bool sirve = !pasado_;
      b_[n_] = 0;
      n_ = 0;
      pasado_ = false;
      return sirve ? b_ : nullptr;
    }
    if (n_ + 1 < sizeof(b_))
      b_[n_++] = c;
    else
      pasado_ = true;
    return nullptr;
  }
  void vaciar() {
    n_ = 0;
    pasado_ = false;
  }

 private:
  char b_[40];
  size_t n_ = 0;
  bool pasado_ = false;
};

// Cuánto entra en un paquete: el enlace se come tres bytes.
inline size_t paquete(size_t mtu) { return mtu < 23 ? 20 : mtu - 3; }

// La ventana para vincular. Se abre sólo desde el cable, con una clave nueva
// cada vez, y se cierra sola: por tiempo, al vincular, o a las tres fallas.
class Ventana {
 public:
  static const uint32_t DURA_MS = 120000;
  static const int FALLAS = 3;

  void abrir(uint32_t ahora, uint32_t clave) {
    desde_ = ahora;
    clave_ = clave % 1000000;
    fallas_ = 0;
    abierta_ = true;
  }
  bool abierta(uint32_t ahora) {
    if (abierta_ && ahora - desde_ >= DURA_MS) abierta_ = false;
    return abierta_;
  }
  void salioBien() { abierta_ = false; }
  void salioMal() {
    if (++fallas_ >= FALLAS) abierta_ = false;
  }
  uint32_t clave() const { return clave_; }

 private:
  uint32_t desde_ = 0;
  uint32_t clave_ = 0;
  int fallas_ = 0;
  bool abierta_ = false;
};

}  // namespace enlace
