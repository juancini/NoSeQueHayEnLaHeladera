# No Se Que Hay en la heladerApp

App Flutter offline-first para recordar qué productos hacen falta en casa.

## Desarrollo

Necesitás Flutter 3.19 o superior y Dart 3.3 o superior. Desde esta carpeta,
generá los proyectos nativos si todavía no existen y luego ejecutá:

```sh
flutter create --platforms=android,ios .
flutter pub get
flutter run
flutter test
```

Para las pruebas, la computadora necesita tener libsodium, que cifra las listas privadas:
`sudo apt install libsodium23` en Debian o Ubuntu, o `brew install libsodium`. La app de
Android ya la trae.

### Build
Para generar una build para Android se utiliza:
```sh
flutter build apk --debug
```

La sincronización local usa mDNS/Bonjour para encontrar teléfonos del mismo hogar
sin ingresar IPs. Android requiere `INTERNET`, `CHANGE_WIFI_MULTICAST_STATE` y
tráfico HTTP local sin cifrar (`android:usesCleartextTraffic="true"`). iOS declara
el acceso a red local y el servicio Bonjour `_groceries._tcp`. Antes de enviar
filas, los teléfonos verifican el par con un intercambio HMAC firmado. El
contenido no está cifrado, tal como especifica el diseño.

La app está organizada por funcionalidades en `lib/features/`. Cada módulo separa
entidades e interfaces de repositorio, implementaciones SQLite y presentación.
`lib/core/` contiene infraestructura compartida; la UI accede a la lógica mediante
repositorios Dart locales, nunca mediante HTTP.

## Estado funcional

- Productos persistidos localmente en SQLite, disponibles sin conexión.
- Lista de compras derivada al consultar: nunca comprado, vencido o marcado vacío.
- Acciones rápidas para marcar comprado, vacío o eliminar.
- Tablero de stickers: se mueven, giran y cambian de tamaño libremente, sin
  superponerse entre sí ni con los nombres. Cada teléfono guarda su propio orden.
- Glitter y brillo de plástico opcionales en cada sticker, que reaccionan a la misma
  luz al moverlos, girarlos o desplazar el tablero.
- Stickers dibujados en la app y guardados como SVG: cada contorno se cierra y se
  rellena solo, y se muestran con un borde blanco recortado. Se pueden cambiar
  después y se sincronizan; todos los teléfonos del hogar necesitan esta versión
  para volver a sincronizar entre sí.
- Varias listas, cada una en su página del cuaderno: compartidas con el hogar o
  privadas, que no ve nadie más y se pueden compartir más adelante. Quien tiene una
  cuenta puede guardarlas ahí, cifradas, para recuperarlas en otro teléfono. Pueden
  ser de cosas que se vuelven a acabar o que se compran una sola vez, como regalos.
- Duración sugerida de 3, 5 o 7 días, o un valor personalizado.
- Recordatorios locales configurables por días y hora; avisan solo cuando hay
  productos faltantes y sus ajustes no se sincronizan entre teléfonos.
- Creación de hogar e invitación/unión mediante QR con secreto aleatorio de 32 bytes.
- Las personas del hogar, cada una con un dibujo propio hecho como los stickers.
- Sincronización bidireccional HTTP autenticada con HMAC-SHA256 sobre la red local;
  descubrimiento automático de teléfonos del mismo hogar y sincronización mientras
  ambas apps están activas en la misma red local. Arranca sola al abrir la app y
  se recupera si algo falla. El ingreso manual de IP queda disponible como
  alternativa de diagnóstico.

El intercambio de filas agrega un cursor local al protocolo para confirmar el cursor
de cambios enviados. Al volver a primer plano se reanuda la búsqueda de pares; las
escrituras locales disparan una sincronización con los pares descubiertos. La app no
promete sincronización con las apps cerradas o suspendidas.

## Licencia

Este proyecto está publicado bajo la licencia MIT. Consulta el archivo [LICENSE](LICENSE)
para ver el texto completo.
