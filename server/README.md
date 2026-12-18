# Servidor de la heladera

Por acá se van a sincronizar los teléfonos de cada hogar que use el plan pago. Para un
teléfono es uno más: usa los mismos mensajes y mezcla los cambios con las mismas
reglas, las de `packages/heladera_sync`. La app lo usa solo si
se construye con `--dart-define=HELADERA_SERVER=https://…`.

## Probarlo

```sh
cd server
dart pub get
dart test
dart run bin/server.dart
```

`dart test` no abre ningún servidor: llama a su código directamente. Para encender uno de
verdad, preguntarle si está bien y pasar una lista entre dos teléfonos:

```sh
dart test -P real
```

Usa un puerto libre y una carpeta temporal, así que no toca nada tuyo. Son unos segundos,
y por eso no corre con las demás.

Para verlo a mano, abrí <http://localhost:8080/health>: tiene que decir `{"ok":true}`.

Para ver dos teléfonos de mentira que nunca se encuentran y terminan iguales:

```sh
dart run example/dos_telefonos.dart
```

## Probarlo con la app

En la computadora, con el teléfono en la misma red Wi-Fi:

```sh
cd server
HELADERA_EMAIL=console HELADERA_SETUP_CODE=un-codigo-bien-largo dart run bin/server.dart
```

Y en otra terminal, desde la carpeta del proyecto, con la IP de la computadora:

```sh
flutter run --dart-define=HELADERA_SERVER=http://192.168.1.20:8080
```

Para probar también los planes sin plata, agregá `HELADERA_STORE=pretend` al servidor y
`--dart-define=HELADERA_STORE=pretend` a la app.

En **Tu hogar** aparece **Sincronización automágica**. El primer teléfono entra con
un email, que acá puede ser cualquiera porque su código se muestra en la ventana del
servidor, y conecta el hogar con el código de arriba. Los demás entran con una invitación
suya y no necesitan una cuenta.

## Configuración

Se lee de variables de entorno:

- `HELADERA_SETUP_CODE`: el código que regala un plan sin vencimiento, de al menos 16
  caracteres. Hace falta para crear hogares mientras la cuenta no tenga un plan.
- `HELADERA_DATA`: la carpeta donde guarda todo. Si no, `data`.
- `PORT`: el puerto. Si no, `8080`.
- `HELADERA_EMAIL`: cómo se mandan los códigos para entrar. Con `console` se muestran en
  la ventana del servidor, solo para probar: quien los ve puede entrar como cualquiera.
  Con `resend` se mandan con [Resend](https://resend.com), y hacen falta también
  `HELADERA_EMAIL_KEY` y `HELADERA_EMAIL_FROM`, como `heladerApp <hola@tudominio.com>`.
  Sin ella, nadie puede entrar con su cuenta ni conectar un hogar desde la app. Lo demás
  anda igual.
- `HELADERA_STORE`: quién cobra. Con `pretend` es una tienda de mentira, solo para probar:
  cualquiera puede tener un plan sin pagar. Con `google` es Google Play, y hace falta
  `HELADERA_GOOGLE_KEY`, la clave en JSON de una cuenta de servicio que pueda ver las
  compras. Sin ella no se vende nada, y lo demás anda igual.
- `HELADERA_ADDRESS_HEADER`: solo detrás de un intermediario, el encabezado donde escribe
  la dirección de quien pide.

Para ver o cambiar a mano el plan de una cuenta, también con el servidor encendido:

```sh
dart run bin/server.dart plan ana@example.com
dart run bin/server.dart plan ana@example.com gift
dart run bin/server.dart plan ana@example.com month 2027-01-31
```

Puede ser `gift`, `trial`, `month`, `year` o `none`. Con una fecha que ya pasó se puede ver
qué pasa cuando vence. Usa la carpeta de `HELADERA_DATA`.

`dart run bin/server.dart check` prueba que SQLite ande, y `restored` se usa después de
recuperar una copia del disco. Para ponerlo en internet, mirá [DEPLOY.md](DEPLOY.md).

## Qué responde

- `GET /health`: si está funcionando.
- `POST /homes`: crea un hogar y conecta al teléfono que lo pide. Necesita el código
  en `X-Setup-Code`. Con una sesión en `X-Session`, el hogar queda a nombre de esa cuenta,
  y si tiene un plan no hace falta el código.
- `POST /homes/link`: lo mismo para un hogar que ya existe y no es de nadie.
- `POST /homes/return`: a quien es dueño de un hogar, lo que necesita para volver a entrar
  desde un teléfono nuevo: su nombre, su secreto del wifi y un código como los de
  `/invites`.
- `POST /homes/remove`: a quien es dueño de un hogar, le permite sacar a alguien. Su clave
  y las invitaciones sin usar dejan de servir, y los demás reciben otro secreto del wifi en
  `GET /sync`.
- `POST /account/code`: manda un código de 6 números a un email. Sirve 10 minutos.
- `POST /account/sign-in`: entra con ese código. La primera vez crea la cuenta.
- `GET /account`: el email, los hogares y el plan de la cuenta.
- `GET`, `PUT` y `DELETE /account/vault`: las listas privadas de la cuenta, cifradas por el
  teléfono. El servidor no puede leerlas: solo se niega a pisar una versión que ese
  teléfono no vio. Los dibujos van aparte, en `/account/vault/drawings/…`.
- `POST /account/purchase`: le da a la cuenta lo que se compró en la tienda. El servidor le
  pregunta a la tienda qué es, y recién cuando lo guardó lo acepta. Si algo falla, la
  tienda devuelve la plata.
- `POST /account/sign-out`: cierra la sesión de ese teléfono.
- `DELETE /account`: borra la cuenta y sus hogares. Los teléfonos no pierden nada.
- `POST /invites`: un código para sumar un teléfono, que sirve una vez y por un día.
  Necesita la clave del teléfono en `Authorization: Bearer …`.
- `POST /invites/accept`: conecta un teléfono con ese código.
- `GET /sync/news`: un pedido que queda abierto. Escribe `!` cuando otro teléfono del
  hogar cambió algo, y `.` cada 25 segundos para que no se corte.
- `GET /sync`, `POST /sync/manifest`, `/sync/images/…` y `POST /sync`: lo mismo que se
  piden dos teléfonos entre sí. Necesitan la clave, la versión de los mensajes en
  `X-Protocol` y la hora del teléfono en `X-Time`. `GET /sync` dice también si el hogar
  es de alguna cuenta. Si su plan venció hace más de 7 días, todos responden 402.

Cada teléfono inventa su propia clave. El servidor solo guarda la huella de las claves
y de los códigos, nunca los escribe en el registro, y repetir un pedido cuya respuesta
se perdió no hace daño.

## Qué guarda

- `central.sqlite`: los hogares, sus teléfonos y las invitaciones. También las cuentas,
  con su email, y para cada hogar con dueño, su nombre y su secreto del wifi. Y las listas
  privadas de quien las guarda, cifradas con una clave que no está en el servidor.
- `homes/`: una carpeta por hogar, con sus listas y sus dibujos. Como mucho 5.000
  productos y 200 MB.

Cada carpeta tiene un `copy-id`, que no hay que guardar en las copias de seguridad. Así,
cuando se recupera una, los teléfonos ven que es otra y vuelven a mandar todo.
