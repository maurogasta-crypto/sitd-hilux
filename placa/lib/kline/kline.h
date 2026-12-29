// El idioma de la ECU, sin tocar un pin: así se prueba en cualquier máquina.
//
// Es el espejo de `lib/features/ecu/kwp.dart` de la app. Si cambia la lista de
// saludos o la de servicios permitidos, cambian las dos en la misma tanda:
// `test/ecu_test.dart` las compara.
//
// LA PLACA SÓLO LEE. `permitido()` es la única puerta de salida hacia la ECU y
// no tiene excepción ni modo oculto.
#pragma once
#include <stddef.h>
#include <stdint.h>

namespace kline {

struct Arranque {
  int numero;
  uint32_t baudios;
  bool rapido;
  int bajoMs;
  uint8_t direccion;
  uint8_t equipo;
};

static const Arranque ARRANQUES[] = {
    {1, 9600, true, 35, 0x13, 0xF0},
    {2, 10400, true, 25, 0x10, 0xF0},
    {3, 10400, true, 25, 0x13, 0xF0},
    {4, 9600, false, 25, 0x13, 0xF1},
    {5, 10400, false, 25, 0x33, 0xF1},
    {6, 10400, true, 25, 0x33, 0xF1},
};
static const int CUANTOS = sizeof(ARRANQUES) / sizeof(ARRANQUES[0]);

static const uint8_t DE_LECTURA[] = {0x01, 0x03, 0x07, 0x09,
                                     0x13, 0x1A, 0x21, 0x3E};

inline bool permitido(const uint8_t* datos, size_t n) {
  if (n == 0 || n > 8) return false;
  for (uint8_t s : DE_LECTURA)
    if (datos[0] == s) return true;
  return false;
}

inline uint8_t suma(const uint8_t* b, size_t n) {
  uint8_t s = 0;
  for (size_t i = 0; i < n; i++) s += b[i];
  return s;
}

// El pulso de arranque es un byte mandado a 200 baudios: cada bit dura 5 ms.
// F0 da 25 ms abajo y 25 arriba; C0 da 35 y 15.
inline uint8_t pulso(int bajoMs) { return bajoMs == 35 ? 0xC0 : 0xF0; }

// Los dos encabezados posibles: el de KWP lleva el largo; el viejo de ISO 9141
// es siempre 68 6A y la respuesta termina cuando hay silencio.
enum Encabezado { KWP, ISO9141 };

// Los dos bytes con que contesta el saludo lento dicen cuál se habla.
inline Encabezado segunClaves(uint8_t k1, uint8_t k2) {
  return (k1 == 0x08 && k2 == 0x08) || (k1 == 0x94 && k2 == 0x94) ? ISO9141
                                                                 : KWP;
}

// Arma la trama en `sale` (hacen falta n + 4 bytes). Devuelve el largo.
inline size_t armar(Encabezado e, const Arranque& a, const uint8_t* datos,
                    size_t n, uint8_t* sale) {
  size_t i = 0;
  if (e == ISO9141) {
    sale[i++] = 0x68;
    sale[i++] = 0x6A;
  } else {
    // 33 no es una ECU sino «quien atienda»: lleva el formato funcional.
    sale[i++] = (a.direccion == 0x33 ? 0xC0 : 0x80) | (uint8_t)n;
    sale[i++] = a.direccion;
  }
  sale[i++] = a.equipo;
  for (size_t k = 0; k < n; k++) sale[i++] = datos[k];
  sale[i] = suma(sale, i);
  return i + 1;
}

// Dónde están los datos de una trama dentro del chorro.
struct Hallada {
  bool hay;
  const uint8_t* datos;
  size_t n;
  uint8_t origen;
  size_t sigue;  // desde dónde seguir buscando
};

// La primera trama entera y con la suma bien desde `i`, salteando el eco: lo
// que lleva como origen al propio equipo lo mandamos nosotros.
inline Hallada buscar(Encabezado e, const uint8_t* b, size_t n, size_t i,
                      uint8_t equipo) {
  while (i + 4 < n) {
    if (e == ISO9141) {
      // Sin largo: se prueban los cortes posibles hasta que cierre la suma.
      if (b[i] == 0x48 && b[i + 1] == 0x6B) {
        size_t tope = i + 11 < n ? i + 11 : n;
        for (size_t fin = tope; fin >= i + 5; fin--)
          if (suma(b + i, fin - 1 - i) == b[fin - 1])
            return {true, b + i + 3, fin - i - 4, b[i + 2], fin};
      }
      i++;
      continue;
    }
    if (!(b[i] & 0x80)) {
      i++;
      continue;
    }
    size_t corto = b[i] & 0x3F;
    size_t cab = corto ? 3 : 4;
    size_t largo = corto ? corto : b[i + 3];
    size_t fin = i + cab + largo;
    if (largo == 0 || fin >= n || suma(b + i, fin - i) != b[fin]) {
      i++;
      continue;
    }
    if (b[i + 2] == equipo) {
      i = fin + 1;
      continue;
    }
    return {true, b + i + cab, largo, b[i + 2], fin + 1};
  }
  return {false, nullptr, 0, 0, n};
}

// ¿Es la respuesta a este pedido? 13 no repite el número.
inline bool contesta(const uint8_t* p, size_t np, const uint8_t* r, size_t nr) {
  if (nr == 0 || r[0] != (uint8_t)(p[0] + 0x40)) return false;
  return np < 2 || p[0] == 0x13 || (nr > 1 && r[1] == p[1]);
}

// «Esperá, ya te contesto»: 7F · servicio · 78.
inline bool pideEspera(const uint8_t* r, size_t n) {
  return n >= 3 && r[0] == 0x7F && r[2] == 0x78;
}

inline int hexa(char c) {
  if (c >= '0' && c <= '9') return c - '0';
  if (c >= 'a' && c <= 'f') return c - 'a' + 10;
  if (c >= 'A' && c <= 'F') return c - 'A' + 10;
  return -1;
}

// Lee «21AD» en `sale`. -1 si no es hexadecimal o no entra.
inline int deHexa(const char* t, uint8_t* sale, size_t cabe) {
  size_t n = 0;
  while (*t) {
    if (*t == ' ' || *t == '\r') {
      t++;
      continue;
    }
    int a = hexa(t[0]);
    int b = a < 0 ? -1 : hexa(t[1]);
    if (b < 0 || n >= cabe) return -1;
    sale[n++] = (uint8_t)(a << 4 | b);
    t += 2;
  }
  return (int)n;
}

}  // namespace kline
