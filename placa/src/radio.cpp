#include "radio.h"

#include <NimBLEDevice.h>
#include <enlace.h>
#include <esp_random.h>
#include <esp_system.h>
#include <freertos/stream_buffer.h>

// Quién puede hablar: sólo un teléfono vinculado, y vincular uno pide la clave
// que la placa dice por el cable. Fuera de esa ventana la clave es un número
// al azar que nadie ve. Y aun vinculado, lo único que se puede es leer.
namespace radio {
namespace {

const uint16_t NADIE = 0xFFFF;
const uint32_t SIN_IDENTIFICAR_MS = 15000;

StreamBufferHandle_t llega = nullptr;
NimBLECharacteristic* sale = nullptr;
enlace::Ventana ventana;
portMUX_TYPE traba = portMUX_INITIALIZER_UNLOCKED;

volatile uint16_t quien = NADIE;
volatile bool seguro = false;
volatile uint32_t desde = 0;
volatile uint16_t mtu = 23;

bool puedeVincular() {
  portENTER_CRITICAL(&traba);
  bool si = ventana.abierta(millis());
  portEXIT_CRITICAL(&traba);
  return si;
}

class Conexion : public NimBLEServerCallbacks {
  void onConnect(NimBLEServer*, NimBLEConnInfo& c) override {
    seguro = false;
    mtu = 23;
    desde = millis();
    quien = c.getConnHandle();
  }
  void onDisconnect(NimBLEServer*, NimBLEConnInfo&, int) override {
    quien = NADIE;
    seguro = false;
  }
  void onMTUChange(uint16_t m, NimBLEConnInfo&) override { mtu = m; }
  uint32_t onPassKeyDisplay() override {
    return puedeVincular() ? ventana.clave() : esp_random() % 1000000;
  }
  void onAuthenticationComplete(NimBLEConnInfo& c) override {
    bool bien = c.isEncrypted() && c.isAuthenticated();
    portENTER_CRITICAL(&traba);
    if (bien)
      ventana.salioBien();
    else
      ventana.salioMal();
    portEXIT_CRITICAL(&traba);
    seguro = bien;
    if (!bien) NimBLEDevice::getServer()->disconnect(c.getConnHandle());
  }
} conexion;

class Entrada : public NimBLECharacteristicCallbacks {
  void onWrite(NimBLECharacteristic* q, NimBLEConnInfo& c) override {
    // El sistema ya no deja escribir sin clave; esto es el segundo candado.
    if (!c.isEncrypted() || !c.isAuthenticated()) return;
    seguro = true;
    NimBLEAttValue v = q->getValue();
    xStreamBufferSend(llega, v.data(), v.size(), 0);
  }
} entrada;

// Junta el renglón y lo manda partido. Con el teléfono lejos no se traba: a
// los dos segundos lo da por perdido y la app se entera por el silencio.
class Salida : public Print {
 public:
  size_t write(uint8_t b) override {
    if (n_ < sizeof(b_)) b_[n_++] = b;
    if (b == '\n') mandar();
    return 1;
  }
  size_t write(const uint8_t* p, size_t n) override {
    for (size_t i = 0; i < n; i++) write(p[i]);
    return n;
  }

 private:
  void mandar() {
    size_t n = n_;
    n_ = 0;
    uint32_t t = millis();
    for (size_t i = 0; i < n;) {
      uint16_t c = quien;
      if (c == NADIE || !seguro) return;
      size_t va = enlace::paquete(mtu);
      if (va > n - i) va = n - i;
      if (sale->notify(b_ + i, va, c)) {
        i += va;
      } else if (millis() - t > 2000) {
        return;
      } else {
        delay(10);
      }
    }
  }
  // La respuesta más larga: 260 bytes en hexadecimal, y un comentario.
  uint8_t b_[1024];
  size_t n_ = 0;
} haciaElTelefono;

// ¿El arranque anterior se cayó? La radio pide picos de corriente: con un
// cargador flojo la placa se reiniciaría sin parar y no andaría ni el cable.
bool vieneDeUnaCaida() {
  switch (esp_reset_reason()) {
    case ESP_RST_PANIC:
    case ESP_RST_INT_WDT:
    case ESP_RST_TASK_WDT:
    case ESP_RST_WDT:
    case ESP_RST_BROWNOUT:
      return true;
    default:
      return false;
  }
}

}  // namespace

void empezar() {
  if (vieneDeUnaCaida()) {
    Serial.println("# sin Bluetooth: la placa se cayó al arrancar");
    return;
  }
  llega = xStreamBufferCreate(512, 1);
  if (!llega || !NimBLEDevice::init(enlace::NOMBRE)) {
    Serial.println("# sin Bluetooth: sigue andando por el cable");
    return;
  }
  NimBLEDevice::setMTU(247);
  // Vinculado, con clave y con el emparejamiento seguro.
  NimBLEDevice::setSecurityAuth(true, true, true);
  NimBLEDevice::setSecurityIOCap(BLE_HS_IO_DISPLAY_ONLY);
  NimBLEServer* s = NimBLEDevice::createServer();
  s->setCallbacks(&conexion, false);
  s->advertiseOnDisconnect(true);
  NimBLEService* v = s->createService(enlace::SERVICIO);
  v->createCharacteristic(enlace::ENTRA,
                          NIMBLE_PROPERTY::WRITE | NIMBLE_PROPERTY::WRITE_ENC |
                              NIMBLE_PROPERTY::WRITE_AUTHEN)
      ->setCallbacks(&entrada);
  sale = v->createCharacteristic(
      enlace::SALE, NIMBLE_PROPERTY::NOTIFY | NIMBLE_PROPERTY::READ |
                        NIMBLE_PROPERTY::READ_ENC |
                        NIMBLE_PROPERTY::READ_AUTHEN);
  s->start();
  NimBLEAdvertising* a = NimBLEDevice::getAdvertising();
  a->setName(enlace::NOMBRE);
  a->start();
}

int leer() {
  uint8_t b;
  if (!llega || xStreamBufferReceive(llega, &b, 1, 0) != 1) return -1;
  return b;
}

void cuidar() {
  uint16_t c = quien;
  if (c != NADIE && !seguro && millis() - desde > SIN_IDENTIFICAR_MS &&
      !puedeVincular()) {
    desde = millis();
    NimBLEDevice::getServer()->disconnect(c);
  }
}

void vincular(Print& cable) {
  if (!sale) {
    cable.println("E 0");
    return;
  }
  portENTER_CRITICAL(&traba);
  ventana.abrir(millis(), esp_random());
  uint32_t clave = ventana.clave();
  portEXIT_CRITICAL(&traba);
  cable.printf("E %06lu %s\n", (unsigned long)clave,
               NimBLEDevice::getAddress().toString().c_str());
}

Print& salida() { return haciaElTelefono; }

}  // namespace radio
