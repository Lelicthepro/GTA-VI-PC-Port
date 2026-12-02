# Validación de rendimiento desde Experimental 04

La referencia de código es `b4a86dc`. Construye y mide cada variante con la
misma configuración antes de decidir si conservar un cambio. Los commits 05 y 06
se mantienen como extremos de control para detectar interacciones entre parches.

| Variante | Cambios respecto a 04 |
| --- | --- |
| `04` | Ninguno. |
| `shadow-journal` | Recorrido del journal de escrituras de 05. |
| `descriptor-writers` | Contabilidad de escritores del fallback de 05. |
| `list-plan` | Metadatos de refresh y escrituras calculados al cerrar la lista en 06. |
| `texture-census` | Instantánea del censo de texturas en el trabajador de 06. |
| `watch-batches` | Retorno temprano de `ask_ahead` de 06. Se aplica solo `watch.rs`, porque el mismo commit incluye una prueba que depende de `list-plan`. |
| `05` | Experimental 05 completo. |
| `06` | Experimental 06 completo. |

## Compilación

En Windows, instala Python 3.11 o posterior, Rust con el toolchain del
repositorio, las herramientas de compilación de C++ y el SDK de Windows.
Usa la CLI de PresentMon 2.x que acepte `--v1_metrics`.

Desde la raíz del repositorio:

```powershell
git fetch origin experimental/06-structural-performance
py -3 scripts/perf-ab.py prepare --output 'I:\SANDISK\victory-ab-04'
py -3 scripts/test-perf-ab.py
```

Por defecto se preparan ocho worktrees y ocho ejecutables Release. Para
construir primero la referencia y el parche del cierre de listas, añade
`--variants list-plan`. También se puede elegir `--variants 05 06` para
confirmar primero los extremos. `--test` ejecuta las pruebas de `victory-gpu`
por cada variante pedida, incluida la base. Si la carga requiere un Agility SDK
local, añade `--agility` con la ruta al directorio que contiene
`D3D12Core.dll`, idéntico para todas las variantes. La captura verifica
compilador, opciones de compilación, SDK y huellas SHA-256 de los binarios.

## Una comparación

Crea un preset JSON con `console` (`series-s` o `series-x`), `cache` (ruta a
la caché caliente), `data_seed` (ruta a una copia inicial de los guardados) y
`env` (mapa de nombres `VICTORY_*` a valores de texto). En `env` guarda
las opciones efectivas de la sesión que quieres reproducir, incluidas
resolución, perfil de memoria, adaptador y flags de diagnóstico. El script
lanza `run` directamente con ese preset y desactiva Frame Generation. Las
rutas de caché y guardados pueden ser relativas al preset. Configura rutas
absolutas en el TOML cuando correspondan. Cada ejecución recibe una copia
propia de `data_seed`. La caché se comparte, así que precalienta la misma
escena con ambos binarios antes de medir y revisa los fallos de caché en
los logs.

```powershell
$workload = Read-Host 'Ruta del ejecutable autorizado para la prueba'
$presentmon = Read-Host 'Ruta de PresentMon x64'
$preset = Read-Host 'Ruta del preset JSON'
$config = Read-Host 'Ruta de victory.toml'
py -3 scripts/perf-ab.py capture --output 'I:\SANDISK\victory-ab-04' --variant list-plan --label list-plan-01 --scenario 'Mismo guardado y recorrido de 120 segundos' --workload $workload --presentmon $presentmon --preset $preset --config $config
```

El orden por defecto es **AB, BA, AB, BA**, con 30 s de calentamiento tras
confirmar que la escena está lista y 120 s de captura por ejecución. Usa el
mismo recorrido, cámara, límite de FPS y modo de presentación. Tras cada
captura, cierra la carga normalmente y confirma si la ejecución fue válida.
El CSV conserva todos los presents de la cadena elegida, incluidos los
marcados como descartados. Una captura ambigua, truncada o con tiempos
incoherentes no cuenta. Los errores detectados, las salidas anómalas y las
regresiones visuales observadas invalidan el ensayo. Los logs y CSV se
conservan incluso si se invalida la ejecución.

Lee `comparison.json` en la carpeta de la sesión. Los deltas son candidato
menos base por pareja. Para el frametime, bajar es mejor. P95 y P99 se
calculan sobre los intervalos individuales de cada captura con rango más
cercano. El 1 % low usa la media del 1 % de intervalos más lentos. Las
métricas cuentan llamadas a Present de la aplicación con FG desactivado,
y los descartes se registran aparte. Si aparecen varios swap chains
relevantes, conserva el CSV y comprueba cuál muestra la escena antes de
comparar.

`report` puede volver a agregar las parejas válidas de una sesión existente:

```powershell
py -3 scripts/perf-ab.py report 'I:\SANDISK\victory-ab-04\sessions\list-plan-01'
```

Conserva el parche solo si el beneficio se reproduce con corrección visual
y estabilidad, incluido el recorrido de streaming. Repite con otro orden
y escena si el efecto es comparable a la variación entre pasadas. Si una
variante individual resulta favorable, prueba su combinación como un A/B
adicional antes de promoverla a referencia.

## Qué medir primero

El tramo de CPU y la ejecución GPU se solapan. Como presupuesto inicial,
mide **30 ms para cada tramo en paralelo** y hasta **3,33 ms para costes
que queden en serie** con el camino de presentación. Son objetivos de
investigación, no tiempos atribuidos a subsistemas. Usa PIX Timing Capture
para comprobar qué solapamiento existe realmente y RGP para identificar
passes de GPU. Toma la captura de perfilado aparte de la medición de FPS.

- **Cierre y preparación de listas.** Compara primero `list-plan`. Mide
  tiempo en los hilos que cierran listas, espera de las listas pendientes
  y huecos de la cola. El plan puede trasladar trabajo a un productor del
  que la cola depende. Hacerlo más temprano solo ayuda si ese tramo puede
  solaparse con ejecución real.
- **Censo de texturas y memoria.** Compara `texture-census` primero con
  `VICTORY_CARD_ACCOUNTING=1` en ambos lados para medir el diagnóstico,
  y captura la referencia de producción con el diagnóstico apagado.
  Comprueba en PIX contención del registro, residencia y paginación.
- **Dependencias y descriptores.** Mide espera de heaps y marcas
  anticipadas. El trabajador de submissions ya existe. DXVK consume
  bloques ordenados fuera del mutex de entrada, VKD3D-Proton conserva los
  waits y signals en su cola de submissions y RADV separa preámbulos
  de los command streams de la carga. En VIctory una fase independiente
  puede adelantarse si las generaciones y las dependencias de memoria
  siguen siendo válidas. Hay que medir la cola y la preparación antes de
  alterar cuándo se publican descriptores o agrupan listas.

Fuentes de implementación y perfilado: [DXVK](https://github.com/doitsujin/dxvk/blob/master/src/dxvk/dxvk_cs.cpp),
[VKD3D-Proton](https://github.com/HansKristian-Work/vkd3d-proton/blob/master/libs/vkd3d/command.c),
[RADV](https://gitlab.freedesktop.org/mesa/mesa/-/blob/main/src/amd/vulkan/radv_queue.c),
[D3D12 multithreading](https://github.com/microsoft/DirectX-Graphics-Samples/tree/master/Samples/Desktop/D3D12Multithreading),
[PIX](https://learn.microsoft.com/en-us/windows/pix/timing-captures/timing-captures-overview),
[RGP](https://gpuopen.com/rgp/) y
[PresentMon](https://github.com/GameTechDev/PresentMon/blob/main/README-ConsoleApplication.md).

Para contrastar registros anteriores sin combinar sus percentiles:

```powershell
$log = Read-Host 'Ruta del log de una sesión anterior'
py -3 scripts/perf-ab.py audit-log $log
```

El resumen conserva los contadores de trabajo ejecutado, dibujos descartados,
tráfico y última muestra acumulada del caché de shaders. Los percentiles por
ventana del runtime siguen siendo estadísticas por ventana. Para decidir
aceptación usa los percentiles globales del CSV de PresentMon.
