# Roby: ayudante autónomo para Luanti

Mod en Lua para [Luanti](https://www.luanti.org) (versión 5.18.1) con un personaje ayudante, Roby, que busca, recolecta y entrega materiales al jugador. Su comportamiento se controla con una **máquina de estados finitos (FSM)** y reglas de decisión.

## Qué hace

- Te acompaña, salta obstáculos de un bloque y flota en el agua.
- Recolecta tierra, piedra, arena y madera en la cantidad exacta que pidas.
- Regresa contigo y te entrega los materiales.
- Avisa por chat si no encuentra recursos, si su inventario se llena o si cancelas la tarea.
- Guarda su inventario, estado y tarea al salir del mundo.

## Estados de la FSM

ESPERANDO → BUSCANDO → MOVIENDOSE → RECOLECTANDO → REGRESANDO → ENTREGANDO → ESPERANDO

Estados de error: ERROR_SIN_RECURSOS, ERROR_INVENTARIO_LLENO, CANCELADO.

## Instalación

1. Instala Luanti y, desde la pestaña **Contenido**, el juego **Minetest Game**.
2. Copia la carpeta `roby` dentro de la carpeta `mods` de Luanti. En Windows: `C:\Users\<usuario>\AppData\Roaming\Minetest\mods`.
3. Crea un mundo con Minetest Game, abre **Selecciona Mods** y activa `roby`.
4. Entra al mundo y escribe los comandos en el chat.

## Comandos

| Comando | Efecto |
|---|---|
| `/roby` | Invoca a Roby cerca de ti |
| `/roby recolectar <material> [cantidad]` | Inicia una tarea (tierra, piedra, arena, madera) |
| `/roby cancelar` | Cancela la tarea y entrega lo recolectado |
| `/roby entregar` | Roby va hacia ti y entrega lo que lleva |
| `/roby estado` | Muestra el estado actual y el progreso |
| `/roby inventario` | Muestra lo que lleva Roby |

Ejemplo: `/roby recolectar piedra 20`

## Documentación

La documentación técnica completa está en la carpeta [`docs`](docs/).

## Autora

Gloria Villarreal castro
