# Servidor de la heladera

Por acá se van a sincronizar los teléfonos de cada hogar que use el plan pago. Por
ahora decide quién entra: crea hogares, hace invitaciones y conoce a cada teléfono
por su clave. Las listas todavía no pasan por acá.

## Probarlo

```sh
cd server
dart pub get
dart test
dart run bin/server.dart
```

Después, abrí <http://localhost:8080/health>: tiene que decir `{"ok":true}`.

## Configuración

Se lee de variables de entorno:

- `HELADERA_SETUP_CODE`: el código que permite crear hogares, de al menos 16
  caracteres. Sin él, nadie puede crearlos.
- `HELADERA_DATA`: la carpeta donde guarda todo. Si no, `data`.
- `PORT`: el puerto. Si no, `8080`.

## Qué responde

- `GET /health`: si está funcionando.
- `POST /homes`: crea un hogar y conecta al teléfono que lo pide. Necesita el código
  en `X-Setup-Code`.
- `POST /invites`: un código para sumar un teléfono, que sirve una vez y por un día.
  Necesita la clave del teléfono en `Authorization: Bearer …`.
- `POST /invites/accept`: conecta un teléfono con ese código.

Cada teléfono inventa su propia clave. El servidor solo guarda la huella de las claves
y de los códigos, nunca los escribe en el registro, y repetir un pedido cuya respuesta
se perdió no hace daño.
