# Truenito

App para la barra de menú de macOS que te avisa cuando el Servicio Meteorológico Nacional (SMN) emite una alerta o un aviso a corto plazo que cubre tu ciudad. Además te muestra en qué horarios conviene tener más cuidado.

> App no oficial, hecha por un particular. No está asociada al SMN.

## Instalar

1. Bajá el zip de la [última versión](https://github.com/jlgasparrini/truenito/releases/latest) y descomprimilo.
2. Abrí la app. Si la abrís desde Descargas, te ofrece moverse a Aplicaciones; aceptá, así puede actualizarse sola.
3. La primera vez, macOS puede decir que no puede verificar al desarrollador, porque la app no está firmada con una cuenta paga de Apple. Abrila con clic derecho → **Abrir**, o desde Configuración del Sistema → Privacidad y seguridad → **Abrir igualmente**.
4. Elegí tu ciudad y permití las notificaciones.

Necesita macOS 13 o superior. Funciona en Mac con Intel y con Apple silicon.

## Qué hace

- **Avisa las alertas del SMN** que cubren tus ciudades, una sola vez por fenómeno. Vuelve a avisar si sube el nivel, una hora antes de que empeore ("Tormentas: pasa a naranja a las 18:00") y cuando termina.
- **Ícono en la barra:** el fenómeno (tormenta, lluvia, viento, nieve) con un punto 🟡🟠🔴. Mientras la alerta está vigente, el ícono se anima: las gotas caen, el rayo titila, el copo gira y el viento se mueve (se puede apagar). Cuando llega algo nuevo, el punto parpadea y suena hasta que abrís el panel: Ping (amarilla), Hero (naranja) o Sosumi ×3 (roja), o los que elijas en Ajustes. El sonido se corta solo a los 2 minutos.
- **Panel:** arriba, el estado en una línea ("● Sin alertas · actualizado hace 2 min") y el clima de ahora (tocalo y se abre la app Tiempo de Apple). Con varias ciudades, una lista dice cómo está cada una y el resto del panel sigue a la que elegís. Después, una tarjeta por fenómeno con sus tramos en una barra fina de colores y los milímetros, ráfagas y granizo que anuncia el SMN.
- **Aviso anticipado:** si el pronóstico marca riesgo moderado o alto, te lo dice a las 8 h o la noche anterior, aunque el SMN no haya emitido una alerta. Se puede apagar.
- **Notificación** que dice cuándo es más probable y qué hacer, con dos botones: **Ver detalles** abre el panel y **Silenciar** corta el parpadeo y el sonido.
- **Pronóstico estimado:** cada 3 horas, el cielo y la lluvia de las próximas 24 h, y los próximos 4 días con su temperatura. Sin alerta, una frase avisa si hay riesgo ("Riesgo moderado de tormenta desde las 14 h"); con una alerta del SMN no aparece, para no competir con ella.
- **Satélite y rayos:** con una alerta de tormenta o rayos a menos de 150 km, el panel muestra un mapa chico con las nubes y los rayos alrededor de tu ciudad. Tocándolo (o con ⌘M) se abre el mapa grande: una ventana con tus ciudades al costado, el mapa que se arrastra y se acerca, y abajo los momentos de la última hora para animarlos o recorrerlos uno por uno.
- **Ajustes:** arriba de Avisos, una tarjeta dice si Truenito te está avisando o qué falta. Varias ciudades y por cuáles avisar, desde qué nivel, el sonido de cada nivel, horario de silencio para las amarillas, una pestaña Barra de menú con vista previa, temperatura y animación, apariencia clara u oscura, abrir al iniciar sesión y actualizaciones automáticas. En Acerca de están las novedades, la ayuda y el enlace para invitar un cafecito.

## Privacidad y consumo

La app no tiene cuentas, publicidad ni analíticas. Solo se conecta con:

- **SMN** (`ssl.smn.gob.ar`): el feed de alertas, cada 5 minutos.
- **Open-Meteo** (`open-meteo.com`): el clima cada 15 minutos, el pronóstico por hora cada 3 horas (cada 15 minutos mientras hay una alerta), la comparación entre modelos cada 3 horas, y la búsqueda de ciudades. Recibe las coordenadas de tus ciudades.
- **NASA GIBS** (`gibs.earthdata.nasa.gov`), **CIRA** (`slider.cira.colostate.edu`) y **Apple Maps**: solo con el panel o la ventana "Satélite y rayos" abiertos, como mucho una vez cada 5 minutos. Las nubes llegan en mosaicos de la zona que estás mirando (1 a 2 MB), así que NASA y Apple saben qué parte del mapa ves; los rayos son de toda la Argentina (unos 100 KB) y se pintan en tu Mac. La última hora suma lo mismo por cada uno de sus 7 momentos.
- **GitHub**: una vez por día, para ver si hay una versión nueva (se puede apagar).

Usa unos 35 MB de memoria y casi nada de CPU. Los archivos de alertas se guardan en `~/Library/Application Support/Truenito` (menos de 1 MB) para no volver a bajarlos.

## Cómo funciona

- **Alertas:** el SMN publica sus alertas en formato [CAP](https://es.wikipedia.org/wiki/Common_Alerting_Protocol), el estándar internacional, en `https://ssl.smn.gob.ar/CAP/AR.php`. Cada alerta trae polígonos, severidad y vigencia; la app revisa si tu ciudad cae dentro de algún polígono.
- **Límite del SMN:** permite 180 descargas de XML cada 10 minutos. La app baja como máximo 80 por consulta, primero los avisos a corto plazo y después los de tu región, así que la primera carga completa puede tardar unos 10 minutos.
- **Sin avisos repetidos:** el SMN reemite cada alerta con un identificador nuevo en cada actualización, así que la app recuerda qué fenómeno y qué nivel ya te avisó.
- **Riesgo por hora:** es una estimación propia sobre el pronóstico de Open-Meteo, no una alerta oficial. Bajo: lluvia de 2 mm/h, ráfagas de 50 km/h o nieve. Moderado: tormenta (códigos WMO 95–99), 7 mm/h, 65 km/h o 1 cm/h de nieve. Alto: 15 mm/h, 90 km/h, 3 cm/h o una tormenta que además trae lluvia o viento moderados.
- **Coincidencia entre modelos:** compara ese pronóstico con los modelos GFS, ECMWF e ICON. Un modelo coincide si marca algún riesgo hasta 3 horas antes o después.

## Preguntas frecuentes

**Al abrirla dice "bajando más alertas…". ¿Está fallando?**
No. El SMN permite pocas descargas por minuto, así que la primera carga completa tarda unos 10 minutos. Mientras tanto ya ves las alertas de tu región.

**No me llegó un aviso.**
Revisá en Ajustes que la ciudad tenga la campana activada, desde qué nivel querés que te avise y, en General, que las notificaciones de macOS estén activadas. Las amarillas no suenan de noche si activaste el horario de silencio.

**¿Por qué el riesgo de las próximas horas es azul y no amarillo?**
Porque no es una alerta oficial: es una estimación propia sobre el pronóstico de Open-Meteo. El amarillo, el naranja y el rojo quedan solo para las alertas del SMN.

**¿Por qué no hay radar?**
No hay un radar público de Argentina que una app pueda usar. Por eso la ventana muestra el satélite GOES-19 y los rayos que detecta.

**¿Es oficial?**
No. La hizo un particular y no está asociada al SMN. Las alertas sí son las oficiales, tal como las publica el SMN.

**¿Cómo la apoyo?**
Es gratis y de código abierto. Si te sirve, podés [invitarme un cafecito](https://cafecito.app/jlgasparrini), contársela a alguien o [reportar un problema](https://github.com/jlgasparrini/truenito/issues/new).

## Desarrollo

Necesita las Command Line Tools de Xcode (no hace falta Xcode).

```sh
swift test                      # tests de la lógica, sin red
./build-app.sh 1.0.0 --dev      # app de desarrollo en build/
open "build/Truenito.app"
./smoke-test.sh                 # abre la app compilada y verifica que consulta al SMN
```

El build de desarrollo agrega **Probar estados** (el tubo de ensayo del panel), que simula cada caso sin consultar al SMN. También genera capturas de cada estado en modo claro y oscuro:

```sh
"build/Truenito.app/Contents/MacOS/Truenito" --snapshots /tmp/capturas
```

Estructura:

- `Sources/SMNCore`: la lógica, sin interfaz y con tests: parser CAP, reglas de aviso, pronóstico y `AlertMonitor`, que consulta al SMN. La red y el disco se inyectan.
- `Sources/Truenito`: la app (AppKit + SwiftUI). `AppModel` es la única fuente de estado.
- `scripts/make-icon.swift`: dibuja el ícono y regenera `Resources/AppIcon.icns`.

Swift 6 con chequeo estricto de concurrencia. La única dependencia es [Sparkle](https://sparkle-project.org), para las actualizaciones. Las pautas para colaborar (también para agentes de IA) están en [AGENTS.md](AGENTS.md).

## Publicar una versión

1. `./build-app.sh X.Y.Z` genera el zip y `build/appcast.xml`, firmados con la clave EdDSA guardada en el Llavero (cuenta `smn-alertas`).
2. Crear la release `vX.Y.Z` en GitHub y subir **los dos** archivos.

Las copias instaladas leen `appcast.xml` de la última release. Si se pierde la clave privada ya no aceptan actualizaciones: hacé un respaldo con `.build/artifacts/sparkle/Sparkle/bin/generate_keys --account smn-alertas -x clave.txt` y guardalo fuera del repo.

## Créditos y licencia

- Alertas: [Servicio Meteorológico Nacional](https://www.smn.gob.ar).
- Satélite y rayos: nubes de [NASA GIBS](https://www.earthdata.nasa.gov/engage/open-data-services-software/earthdata-developer-portal/gibs-api) y rayos de [CIRA/RAMMB SLIDER](https://slider.cira.colostate.edu), satélite GOES-19, sobre Apple Maps.
- Clima, pronóstico y búsqueda de ciudades: [Open-Meteo](https://open-meteo.com), con licencia [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/).
- Actualizaciones: [Sparkle](https://sparkle-project.org) (MIT).

Código bajo licencia [MIT](LICENSE).
