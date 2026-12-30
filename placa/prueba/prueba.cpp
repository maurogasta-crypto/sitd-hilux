// El banco de la placa, sin placa:
//   g++ -std=c++17 -Wall -Wextra -Werror -I placa/lib/kline
//       -I placa/lib/enlace placa/prueba/prueba.cpp -o /tmp/p && /tmp/p
//
// Las tramas son de una captura real de Techstream en un Corolla D-4D de línea
// K (hit-karlsruhe.de), no inventadas.
#include <enlace.h>
#include <kline.h>

#include <cstdio>
#include <cstring>
#include <vector>

using namespace kline;
using Bytes = std::vector<uint8_t>;

static int fallas = 0;
static void ver(bool bien, const char* que) {
  printf("%s %s\n", bien ? "ok  " : "MAL ", que);
  if (!bien) fallas++;
}

static Bytes unir(std::initializer_list<Bytes> partes) {
  Bytes t;
  for (const auto& p : partes) t.insert(t.end(), p.begin(), p.end());
  return t;
}

static Bytes trama(Encabezado e, const Arranque& a, const Bytes& d) {
  Bytes s(d.size() + 4);
  s.resize(armar(e, a, d.data(), d.size(), s.data()));
  return s;
}

int main() {
  const Arranque& toyota = ARRANQUES[0];

  ver(trama(KWP, toyota, {0x81}) == Bytes({0x81, 0x13, 0xF0, 0x81, 0x05}),
      "el saludo de Techstream sale igual, con su suma");
  ver(trama(KWP, ARRANQUES[5], {0x81}) == Bytes({0xC1, 0x33, 0xF1, 0x81, 0x66}),
      "el saludo normalizado es el de la norma");
  ver(trama(ISO9141, ARRANQUES[4], {0x01, 0x00}) ==
          Bytes({0x68, 0x6A, 0xF1, 0x01, 0x00, 0xC4}),
      "el encabezado viejo no lleva largo");

  const Bytes hola = {0x83, 0xF0, 0x13, 0xC1, 0xE9, 0x8F};
  Bytes b = hola;
  b.push_back(suma(b.data(), b.size()));
  Hallada h = buscar(KWP, b.data(), b.size(), 0, 0xF0);
  ver(h.hay && h.datos[0] == 0xC1 && h.n == 3 && h.origen == 0x13,
      "reconoce la respuesta al saludo");

  Bytes eco = trama(KWP, toyota, {0x01, 0x9C});
  Bytes resp = {0x86, 0xF0, 0x13, 0x41, 0x9C, 0x48, 0x39, 0x41, 0x40};
  resp.push_back(suma(resp.data(), resp.size()));
  Bytes todo = unir({eco, resp});
  h = buscar(KWP, todo.data(), todo.size(), 0, 0xF0);
  ver(h.hay && h.n == 6 && h.datos[2] == 0x48, "saltea el eco del pedido");
  Bytes ruido = unir({{0x00, 0xFF, 0x12}, eco, resp});
  h = buscar(KWP, ruido.data(), ruido.size(), 0, 0xF0);
  ver(h.hay && h.datos[2] == 0x48, "el ruido de adelante no la pierde");
  Bytes rota = todo;
  rota[rota.size() - 2] ^= 1;
  ver(!buscar(KWP, rota.data(), rota.size(), 0, 0xF0).hay,
      "con un bit cambiado no se acepta");
  ver(!buscar(KWP, todo.data(), todo.size() - 1, 0, 0xF0).hay,
      "a medio llegar tampoco");

  Bytes larga(1 + 3 + 70);
  larga[0] = 0x80, larga[1] = 0xF0, larga[2] = 0x13, larga[3] = 70;
  larga[4] = 0x61;
  larga.push_back(suma(larga.data(), larga.size()));
  h = buscar(KWP, larga.data(), larga.size(), 0, 0xF0);
  ver(h.hay && h.n == 70, "las de más de 63 llevan el largo aparte");

  Bytes vieja = {0x48, 0x6B, 0x10, 0x41, 0x0C, 0x11, 0x80};
  vieja.push_back(suma(vieja.data(), vieja.size()));
  Bytes ecoViejo = trama(ISO9141, ARRANQUES[4], {0x01, 0x0C});
  Bytes todoViejo = unir({ecoViejo, vieja});
  h = buscar(ISO9141, todoViejo.data(), todoViejo.size(), 0, 0xF1);
  ver(h.hay && h.n == 4 && h.datos[2] == 0x11, "lee también el formato viejo");

  const uint8_t p[] = {0x01, 0x9C};
  const uint8_t otra[] = {0x41, 0x0C, 0};
  const uint8_t si[] = {0x41, 0x9C, 0};
  const uint8_t p13[] = {0x13, 0xFF, 0x00};
  const uint8_t r13[] = {0x53, 0x01, 0x30};
  const uint8_t espere[] = {0x7F, 0x21, 0x78};
  ver(!contesta(p, 2, otra, 3) && contesta(p, 2, si, 3),
      "una respuesta atrasada no pasa por otra");
  ver(contesta(p13, 3, r13, 3), "la de los códigos no repite el número");
  ver(pideEspera(espere, 3), "reconoce el «esperá»");

  int abiertos = 0;
  for (int s = 0; s < 256; s++) {
    const uint8_t d[] = {(uint8_t)s, 0};
    if (permitido(d, 2)) abiertos++;
  }
  ver(abiertos == 8, "de los 256 servicios salen ocho, todos de lectura");
  bool cerrado = true;
  for (int s : {0x04, 0x10, 0x11, 0x14, 0x27, 0x2E, 0x2F, 0x30, 0x31, 0x34,
                0x36, 0x3B, 0x3D, 0xA5}) {
    const uint8_t d[] = {(uint8_t)s, 0};
    cerrado = cerrado && !permitido(d, 2);
  }
  ver(cerrado, "mover piezas, borrar códigos, escribir y reiniciar: cerrados");
  const uint8_t nueve[9] = {0x21};
  ver(!permitido(nueve, 9) && !permitido(nueve, 0), "ni largos ni vacíos");

  // Bit por bit: arranque en 0, ocho bits desde el menor, y uno de parada.
  auto bajo = [](uint8_t x) {
    int ms = 5;
    for (int i = 0; i < 8 && !((x >> i) & 1); i++) ms += 5;
    return ms;
  };
  ver(bajo(pulso(35)) == 35 && bajo(pulso(25)) == 25,
      "el pulso dura lo que tiene que durar");
  ver(segunClaves(0x08, 0x08) == ISO9141 && segunClaves(0xE9, 0x8F) == KWP,
      "las claves del saludo lento dicen qué se habla");

  uint8_t d[4];
  ver(deHexa(" 21aD\r", d, 4) == 2 && d[1] == 0xAD, "lee el pedido escrito");
  ver(deHexa("2", d, 4) == -1 && deHexa("2G", d, 4) == -1 &&
          deHexa("0102030405", d, 4) == -1,
      "y rechaza lo que no se entiende");

  // El Bluetooth.
  enlace::Renglon r;
  auto escribir = [&](const char* t) {
    const char* salio = nullptr;
    while (*t)
      if (const char* x = r.sumar(*t++)) salio = x;
    return salio;
  };
  ver(!escribir("P 21") && !strcmp(escribir("AD\n"), "P 21AD"),
      "junta un renglón que llega partido");
  ver(!escribir("P 010C010C010C010C010C010C010C010C010C010C010C\n") &&
          !strcmp(escribir("V\n"), "V"),
      "uno que no entra se descarta entero, y el que sigue anda");
  ver(enlace::paquete(23) == 20 && enlace::paquete(247) == 244 &&
          enlace::paquete(0) == 20,
      "lo que entra en un paquete");
  enlace::Ventana v;
  ver(!v.abierta(0), "nadie se vincula si no se pide por el cable");
  v.abrir(0xFFFFF000u, 7123456);
  ver(v.clave() == 123456 && v.abierta(0xFFFFF000u) &&
          v.abierta(0xFFFFF000u + 119999) && !v.abierta(0xFFFFF000u + 120000),
      "la ventana dura dos minutos, aunque el reloj dé la vuelta");
  v.abrir(0, 1);
  v.salioMal();
  v.salioMal();
  bool dos = v.abierta(1);
  v.salioMal();
  ver(dos && !v.abierta(1), "a las tres claves malas se cierra");
  v.abrir(0, 1);
  v.salioBien();
  ver(!v.abierta(1), "y al vincular uno, también");

  printf("%s: %d fallas\n", fallas ? "MAL" : "bien", fallas);
  return fallas ? 1 : 0;
}
