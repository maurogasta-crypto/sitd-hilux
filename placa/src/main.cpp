// La placa: hace los tiempos de la línea K, que un teléfono no puede sostener,
// y le habla a la app con renglones de texto, por el cable USB o por Bluetooth
// (`radio.cpp`). Se le contesta por donde preguntó.
//
//   Se manda      Contesta
//   C             C 1   contestó el saludo 1      C 0   ninguno
//   P 21AD        R 61AD...   N   sin respuesta   X   prohibido
//   S             un recorrido completo, para leerlo en un terminal
//   V             la versión
//   E             E 012345 aa:bb:…   la clave para vincular un teléfono. Sólo por el
//                 cable: el que la pide tiene la placa en la mano.
//
// Lo que empieza con # es un comentario.
//
// Los únicos pines que la placa maneja son la transmisión de la línea K y la
// luz. No hay relés, ni salidas, ni órdenes: ver `permitido()` en kline.h.
#include <Arduino.h>
#include <enlace.h>
#include <kline.h>

#include "radio.h"

using namespace kline;

static const char* VERSION = "placa-3";

static const int PIN_TX = 17;  // al pin 4 (TX) del L9637D
static const int PIN_RX = 16;  // al pin 1 (RX) del L9637D
static const int PIN_LUZ = 2;

// Los tiempos que usa Techstream con un Toyota diésel de línea K.
static const uint32_t ENTRE_PEDIDOS_MS = 200;
static const uint32_t ENTRE_BYTES_MS = 10;
static const uint32_t REPOSO_MS = 1000;
static const uint32_t SILENCIO_MS = 60;    // fin de la respuesta
static const uint32_t PRIMER_BYTE_MS = 400;
static const uint32_t MANTENER_MS = 2500;  // la ECU corta a los 5 segundos

// A quién se le contesta: el cable o el teléfono.
static Print* quien = &Serial;

static const Arranque* abierto = nullptr;
static Encabezado encabezado = KWP;
static uint32_t ultimo = 0;
static int mudos = 0;

static uint8_t chorro[300];
static size_t cuantos = 0;

static void imprimir(const uint8_t* b, size_t n, bool separados) {
  for (size_t i = 0; i < n; i++) {
    if (separados && i) quien->print(' ');
    quien->printf("%02X", b[i]);
  }
}

static void vaciar() {
  while (Serial2.available()) Serial2.read();
}

// Junta bytes hasta que haya silencio.
static void escuchar(uint32_t primero) {
  cuantos = 0;
  uint32_t t = millis();
  uint32_t espera = primero;
  while (millis() - t < espera && cuantos < sizeof(chorro)) {
    if (Serial2.available()) {
      chorro[cuantos++] = (uint8_t)Serial2.read();
      t = millis();
      espera = SILENCIO_MS;
    } else {
      delay(1);
    }
  }
  ultimo = millis();
}

static void mandar(const uint8_t* datos, size_t n, bool deCorrido) {
  uint8_t trama[16];
  size_t largo = armar(encabezado, *abierto, datos, n, trama);
  vaciar();
  for (size_t i = 0; i < largo; i++) {
    Serial2.write(trama[i]);
    Serial2.flush();
    if (!deCorrido && i + 1 < largo) delay(ENTRE_BYTES_MS);
  }
}

// Manda y espera. Devuelve la trama que contesta, o ninguna.
static Hallada pedir(const uint8_t* datos, size_t n) {
  while (millis() - ultimo < ENTRE_PEDIDOS_MS) delay(1);
  mandar(datos, n, false);
  // El eco llega primero y enseguida: la respuesta puede venir detrás, después
  // de un silencio más largo que el de adentro de una trama.
  uint32_t desde = millis();
  size_t junto = 0;
  uint32_t tope = PRIMER_BYTE_MS;
  while (millis() - desde < tope && junto < sizeof(chorro)) {
    if (!Serial2.available()) {
      delay(1);
      continue;
    }
    chorro[junto++] = (uint8_t)Serial2.read();
    // Mientras sigan llegando bytes no se corta: una respuesta larga tarda.
    desde = millis();
    size_t i = 0;
    for (;;) {
      // ISO 9141 no trae largo: se decide recién cuando hay silencio.
      if (encabezado == ISO9141) {
        uint32_t s = millis();
        while (!Serial2.available() && millis() - s < SILENCIO_MS) delay(1);
        if (Serial2.available()) break;
      }
      Hallada h = buscar(encabezado, chorro, junto, i, abierto->equipo);
      if (!h.hay) break;
      if (contesta(datos, n, h.datos, h.n)) {
        ultimo = millis();
        mudos = 0;
        return h;
      }
      if (pideEspera(h.datos, h.n)) {
        desde = millis();
        tope = 5000;
      } else if (h.datos[0] == 0x7F) {
        // Un «no» también es una respuesta: la ECU está viva. Se cuenta, que
        // no es lo mismo que el silencio.
        quien->print("# dice que no: ");
        imprimir(h.datos, h.n, true);
        quien->println();
        ultimo = millis();
        mudos = 0;
        return {false, nullptr, 0, 0, 0};
      }
      i = h.sigue;
    }
  }
  ultimo = millis();
  mudos++;
  return {false, nullptr, 0, 0, 0};
}

static bool saludoRapido(const Arranque& a) {
  Serial2.begin(200, SERIAL_8N1, PIN_RX, PIN_TX);
  delay(REPOSO_MS);
  Serial2.write(pulso(a.bajoMs));
  Serial2.flush();
  Serial2.updateBaudRate(a.baudios);
  const uint8_t hola[] = {0x81};
  mandar(hola, 1, true);
  escuchar(PRIMER_BYTE_MS);
  // El eco puede venir separado de la respuesta por más que un silencio.
  if (!buscar(KWP, chorro, cuantos, 0, a.equipo).hay) {
    size_t eco = cuantos;
    uint8_t antes[32];
    if (eco > sizeof(antes)) eco = sizeof(antes);
    memcpy(antes, chorro, eco);
    escuchar(PRIMER_BYTE_MS);
    if (eco + cuantos <= sizeof(chorro)) {
      memmove(chorro + eco, chorro, cuantos);
      memcpy(chorro, antes, eco);
      cuantos += eco;
    }
  }
  size_t i = 0;
  for (;;) {
    Hallada h = buscar(KWP, chorro, cuantos, i, a.equipo);
    if (!h.hay) return false;
    if (h.datos[0] == 0xC1) return true;
    i = h.sigue;
  }
}

static bool saludoLento(const Arranque& a) {
  // La dirección, a 5 baudios y a mano: el puerto no baja tanto.
  Serial2.end();
  pinMode(PIN_TX, OUTPUT);
  digitalWrite(PIN_TX, HIGH);
  delay(REPOSO_MS);
  digitalWrite(PIN_TX, LOW);
  delay(200);
  for (int i = 0; i < 8; i++) {
    digitalWrite(PIN_TX, (a.direccion >> i) & 1 ? HIGH : LOW);
    delay(200);
  }
  digitalWrite(PIN_TX, HIGH);
  Serial2.begin(a.baudios, SERIAL_8N1, PIN_RX, PIN_TX);
  vaciar();
  // 55 · clave 1 · clave 2, y se devuelve la segunda dada vuelta.
  uint8_t r[3];
  size_t n = 0;
  uint32_t t = millis();
  while (n < 3 && millis() - t < 700) {
    if (!Serial2.available()) continue;
    uint8_t b = (uint8_t)Serial2.read();
    if (n == 0 && b != 0x55) continue;
    r[n++] = b;
  }
  cuantos = n;
  memcpy(chorro, r, n);
  if (n < 3) return false;
  encabezado = segunClaves(r[1], r[2]);
  delay(30);
  Serial2.write((uint8_t)~r[2]);
  Serial2.flush();
  uint32_t fin = millis();
  bool cerro = false;
  while (millis() - fin < 100)
    if (Serial2.available() && Serial2.read() == (uint8_t)~a.direccion)
      cerro = true;
  ultimo = millis();
  return cerro;
}

static bool saludar(const Arranque& a, bool contar) {
  abierto = &a;
  encabezado = KWP;
  mudos = 0;
  bool anduvo = a.rapido ? saludoRapido(a) : saludoLento(a);
  if (contar) {
    quien->printf("# saludo %d (%lu baudios, %s, %02X/%02X): %s ", a.numero,
                  (unsigned long)a.baudios, a.rapido ? "rapido" : "lento",
                  a.direccion, a.equipo, anduvo ? "CONTESTO" : "nada");
    imprimir(chorro, cuantos, true);
    quien->println();
  }
  if (!anduvo) abierto = nullptr;
  digitalWrite(PIN_LUZ, anduvo ? HIGH : LOW);
  return anduvo;
}

static int conectar() {
  for (const Arranque& a : ARRANQUES)
    for (int vez = 0; vez < 2; vez++)
      if (saludar(a, true)) return a.numero;
  return 0;
}

// La única puerta: todo lo que sale hacia la ECU fuera del saludo pasa por acá.
static char preguntar(const uint8_t* datos, size_t n, Hallada* sale) {
  if (!permitido(datos, n)) return 'X';
  if (!abierto) return 'N';
  Hallada h = pedir(datos, n);
  if (!h.hay && mudos >= 3) {
    // Varias seguidas sin contestar: puede haber cortado. Se saluda de nuevo
    // con lo mismo y se prueba una vez más.
    const Arranque* a = abierto;
    if (saludar(*a, false)) h = pedir(datos, n);
    mudos = 0;
    if (!abierto) return 'N';
  }
  if (!h.hay) return 'N';
  *sale = h;
  return 'R';
}

static void contestar(const uint8_t* datos, size_t n) {
  Hallada h;
  char c = preguntar(datos, n, &h);
  if (c == 'R') {
    quien->print("R ");
    imprimir(h.datos, h.n, false);
    quien->println();
  } else {
    quien->println(c);
  }
}

static void recorrido() {
  quien->printf("# %s\n", VERSION);
  int n = conectar();
  quien->printf("C %d\n", n);
  if (!n) {
    quien->println("# No contesto ninguno. Mirar: contacto puesto, los 12 V "
                   "en VS, la masa y el pin 7.");
    return;
  }
  static const uint8_t LISTA[][2] = {
      {0x21, 0xAD}, {0x21, 0x9C}, {0x01, 0x9C}, {0x21, 0x0C}, {0x01, 0x0C},
      {0x21, 0x05}, {0x01, 0x05}, {0x21, 0x23}, {0x01, 0x96}, {0x01, 0x91},
      {0x1A, 0x80}, {0x01, 0x00}, {0x01, 0x20}, {0x01, 0x80}, {0x01, 0xC0},
      {0x01, 0xE0}, {0x21, 0x00}, {0x21, 0x20}, {0x21, 0x40}, {0x21, 0x60},
      {0x21, 0x80}, {0x21, 0xA0}, {0x21, 0xC0}, {0x21, 0xE0}};
  for (const auto& p : LISTA) {
    quien->printf("P %02X%02X\n", p[0], p[1]);
    contestar(p, 2);
  }
  quien->println("# fin");
}

static void atender(char* t, Print* aQuien) {
  quien = aQuien;
  while (*t == ' ') t++;
  if (*t == 'C') {
    quien->printf("C %d\n", conectar());
  } else if (*t == 'S') {
    recorrido();
  } else if (*t == 'V') {
    quien->printf("V %s\n", VERSION);
  } else if (*t == 'E') {
    if (quien == &Serial)
      radio::vincular(Serial);
    else
      quien->println("X");
  } else if (*t == 'P') {
    uint8_t datos[8];
    int n = deHexa(t + 1, datos, sizeof(datos));
    if (n <= 0)
      quien->println("X");
    else
      contestar(datos, (size_t)n);
  } else if (*t) {
    quien->println("# Se manda C, P 21AD, S, V o E");
  }
}

void setup() {
  pinMode(PIN_LUZ, OUTPUT);
  digitalWrite(PIN_LUZ, LOW);
  // En alto la línea K queda suelta: la placa enciende sin tocar nada.
  pinMode(PIN_TX, OUTPUT);
  digitalWrite(PIN_TX, HIGH);
  Serial.begin(115200);
  Serial.printf("# %s lista. Se manda C, P 21AD, S, V o E\n", VERSION);
  radio::empezar();
}

void loop() {
  static enlace::Renglon delCable, delTelefono;
  while (Serial.available())
    if (char* t = delCable.sumar((char)Serial.read())) atender(t, &Serial);
  for (int b; (b = radio::leer()) >= 0;)
    if (char* t = delTelefono.sumar((char)b)) atender(t, &radio::salida());
  radio::cuidar();
  if (abierto && millis() - ultimo > MANTENER_MS) {
    quien = &Serial;
    const uint8_t sigo[] = {0x3E};
    Hallada h;
    preguntar(sigo, 1, &h);
  }
  delay(1);
}
