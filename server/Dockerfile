# Se construye desde la carpeta del proyecto, porque usa packages/ y server/:
#   docker build -f server/Dockerfile -t heladera .
FROM dart:stable

WORKDIR /app
COPY packages packages
COPY server server

WORKDIR /app/server
RUN dart pub get
# Prepara todo y prueba que SQLite ande. Si no anda, la imagen no se construye.
RUN dart run bin/server.dart check

ENV HELADERA_DATA=/data PORT=8080
EXPOSE 8080
CMD ["dart", "run", "bin/server.dart"]
