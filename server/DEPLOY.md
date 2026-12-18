# Poner el servidor en internet

Con [Fly.io](https://fly.io): corre el contenedor, le da un disco y una dirección con
`https`. Es pago; mirá los precios antes de empezar. Todo se hace desde la carpeta del
proyecto, no desde `server/`.

## La primera vez

1. Creá una cuenta, instalá `flyctl` y entrá:

   ```sh
   fly auth login
   ```

2. Elegí un nombre y ponelo en `app`, en `server/fly.toml`. Es parte de la dirección:
   `https://EL-NOMBRE.fly.dev`. Mirá también la región, `primary_region`: conviene la más
   cercana. `fly platform regions` las muestra.

3. Creá la aplicación y su disco, en la misma región:

   ```sh
   fly apps create EL-NOMBRE
   fly volumes create heladera_data --size 1 --region gru --config server/fly.toml
   ```

4. Inventá el código que permite conectar hogares, de 16 caracteres o más, y guardalo en
   un lugar seguro. No va en ningún archivo del proyecto.

   ```sh
   fly secrets set HELADERA_SETUP_CODE='...' --config server/fly.toml
   ```

5. Agregá cómo mandar los códigos para entrar. Hace falta un dominio y una cuenta en el
   servicio de emails. Sin esto, la app no puede conectar ningún hogar:

   ```sh
   fly secrets set HELADERA_EMAIL=resend HELADERA_EMAIL_KEY='...' \
     HELADERA_EMAIL_FROM='heladerApp <hola@tudominio.com>' --config server/fly.toml
   ```

   Nunca uses `console` en internet: muestra los códigos en el registro. Tampoco
   `HELADERA_STORE=pretend`, que regala los planes.

6. Subilo. La única máquina es a propósito, porque el disco es de una sola:

   ```sh
   fly deploy . --config server/fly.toml --dockerfile server/Dockerfile --ha=false
   ```

7. Abrí `https://EL-NOMBRE.fly.dev/health`. Tiene que decir `{"ok":true}`.

## La app

```sh
flutter build apk --dart-define=HELADERA_SERVER=https://EL-NOMBRE.fly.dev
```

Instalala en cada teléfono. En **Tu hogar**, el primero entra con su email y conecta el
hogar con el código del paso 4, y los demás entran con una invitación suya.

## Después

- **Una versión nueva:** el mismo `fly deploy`. Corta unos segundos y los teléfonos se
  reconectan solos. Si el servidor nuevo no puede usar SQLite, ni se llega a construir.
- **Regalarle el plan a alguien** que ya entró con su email, sin darle el código:

  ```sh
  fly ssh console --config server/fly.toml -C "dart run bin/server.dart plan ana@example.com gift"
  ```

- **Cobrar con Google Play**, cuando tengas la cuenta de desarrollador:

  1. En Play Console, creá la aplicación con el id `com.heladerapp` y una suscripción con el
     id `plan`. Adentro van dos planes básicos que se renuevan solos, `month` y `year`, y
     en cada uno una oferta con la primera semana gratis.
  2. En Google Cloud, activá *Google Play Android Developer API* y creá una cuenta de
     servicio con una clave en JSON. En Play Console, invitala como usuaria con permiso
     para ver los datos financieros y administrar los pedidos y las suscripciones.
  3. Guardá la clave como secreto. No va en ningún archivo del proyecto:

     ```sh
     fly secrets set HELADERA_STORE=google HELADERA_GOOGLE_KEY="$(cat clave.json)" \
       --config server/fly.toml
     ```

- **Ver qué pasa:** `fly logs --config server/fly.toml`. No dice nombres, productos ni
  claves.

## Copias de seguridad

Fly copia el disco todos los días, y `fly.toml` pide guardar 14 días. Además, cada
teléfono tiene todo lo de su hogar: si se pierden las listas del servidor, las vuelven a
mandar. Lo que solo está en el servidor es quién puede entrar.

Para recuperar una copia:

1. Creá un disco nuevo a partir de ella y usalo en lugar del otro:

   ```sh
   fly volumes list --config server/fly.toml
   fly volumes snapshots list ID-DEL-DISCO
   fly volumes create heladera_data --snapshot-id ID-DE-LA-COPIA --region gru --config server/fly.toml
   ```

2. **No te saltees este paso.** Con el servidor ya usando ese disco:

   ```sh
   fly ssh console --config server/fly.toml -C "dart run bin/server.dart restored"
   fly apps restart EL-NOMBRE
   ```

   Sin él, los teléfonos creen que el servidor sabe cosas que la copia no tiene, y no se
   las vuelven a mandar.

3. Si después de esa copia sacaste a alguien de un hogar, vuelve a estar adentro. Sacalo
   de nuevo.
