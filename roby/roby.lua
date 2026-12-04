-- ROBY: Agente con maquina de estados finitos (FSM)
--
-- Estados:
--   ESPERANDO -> BUSCANDO -> MOVIENDOSE -> RECOLECTANDO -> REGRESANDO -> ENTREGANDO -> ESPERANDO
-- Estados de error / cancelacion:
--   ERROR_SIN_RECURSOS, ERROR_INVENTARIO_LLENO, CANCELADO
--   (avisan al jugador, entregan lo que lleven y vuelven a ESPERANDO)

local CAPACIDAD = 50           -- maximo de items que carga Roby
local CANTIDAD_POR_DEFECTO = 10
local TIEMPO_MAX_LLEGADA = 12  -- segundos antes de rendirse si no logra llegar

local OBJETIVOS = {
    tierra = {"default:dirt", "default:dirt_with_grass"},
    piedra = {"default:stone"},
    arena = {"default:sand", "default:desert_sand"},
    madera = {
        "default:tree", "default:jungletree", "default:pine_tree",
        "default:acacia_tree", "default:aspen_tree",
    },
}

-- Estados que necesitan una tarea activa para tener sentido
local ESTADOS_DE_TAREA = {
    BUSCANDO = true,
    MOVIENDOSE = true,
    RECOLECTANDO = true,
}

-- ======================= FUNCIONES AUXILIARES =======================

local function mover_hacia(self, destino, rapidez, en_agua)
    local pos = self.object:get_pos()
    local vel = self.object:get_velocity()

    local dx = destino.x - pos.x
    local dz = destino.z - pos.z
    local largo = math.sqrt(dx * dx + dz * dz)

    if largo < 0.01 then
        self.object:set_velocity({x = 0, y = vel.y, z = 0})
        return
    end

    dx = dx / largo
    dz = dz / largo

    self.object:set_yaw(minetest.dir_to_yaw({x = dx, y = 0, z = dz}))
    self.object:set_velocity({x = dx * rapidez, y = vel.y, z = dz * rapidez})

    -- Detectar un bloque enfrente y saltar
    local delante = {x = pos.x + dx * 0.8, y = pos.y + 0.5, z = pos.z + dz * 0.8}
    local nodo = minetest.get_node(delante)
    local def = minetest.registered_nodes[nodo.name]
    local hay_bloque = def and def.walkable

    if hay_bloque and (en_agua or math.abs(vel.y) < 0.1) then
        self.object:set_velocity({x = dx * rapidez, y = 6, z = dz * rapidez})
    end
end

local function detener(self)
    local vel = self.object:get_velocity()
    self.object:set_velocity({x = 0, y = vel.y, z = 0})
end

local function total_items(inventario)
    local total = 0
    for _, cantidad in pairs(inventario) do
        total = total + cantidad
    end
    return total
end

local function buscar_bloque(pos, nombres)
    local fy = math.floor(pos.y + 0.5)
    local minp = {x = math.floor(pos.x) - 10, y = fy - 1, z = math.floor(pos.z) - 10}
    local maxp = {x = math.floor(pos.x) + 10, y = fy + 4, z = math.floor(pos.z) + 10}

    local lista = minetest.find_nodes_in_area(minp, maxp, nombres)
    local mejor, mejor_dist = nil, math.huge

    for _, p in ipairs(lista) do
        local horizontal = math.sqrt((p.x - pos.x) ^ 2 + (p.z - pos.z) ^ 2)
        if horizontal > 1.2 then
            local d = vector.distance(pos, p)
            if d < mejor_dist then
                mejor, mejor_dist = p, d
            end
        end
    end

    return mejor
end

local function es_objetivo(posicion, nombres)
    local n = minetest.get_node(posicion).name
    for _, nombre in ipairs(nombres) do
        if n == nombre then return true end
    end
    return false
end

-- Manda un mensaje al jugador dueno de Roby
local function avisar(self, texto)
    texto = "[Roby] " .. texto
    if self.dueno then
        minetest.chat_send_player(self.dueno, texto)
    else
        minetest.chat_send_all(texto)
    end
end

-- Cambia de estado (unico punto de transicion de la FSM)
local function cambiar_estado(self, nuevo, mensaje)
    minetest.log("action", "[Roby] " .. tostring(self.estado) .. " -> " .. nuevo)
    self.estado = nuevo
    self.temporizador = 0
    if mensaje then
        avisar(self, mensaje)
    end
end

-- Pasa el inventario de Roby al jugador
local function entregar_al_jugador(self, jugador)
    local inv = jugador:get_inventory()
    local entregados = 0
    local restante = {}

    for item, cantidad in pairs(self.inventario) do
        local sobrante = inv:add_item("main", ItemStack(item .. " " .. cantidad))
        local quedan = sobrante:get_count()
        entregados = entregados + (cantidad - quedan)
        if quedan > 0 then
            restante[item] = quedan
        end
    end

    self.inventario = restante

    if entregados == 0 then
        avisar(self, "No tengo nada que entregarte.")
    elseif next(restante) then
        avisar(self, "Te entregue " .. entregados .. " items, pero tu inventario esta lleno.")
    else
        avisar(self, "Te entregue " .. entregados .. " items.")
    end
end

-- Jugador dueno (o el mas cercano si no hay dueno). Devuelve jugador y distancia.
local function jugador_de(self, pos)
    if self.dueno then
        local j = minetest.get_player_by_name(self.dueno)
        if j then
            return j, vector.distance(pos, j:get_pos())
        end
        return nil, math.huge
    end

    local mejor, mejor_d = nil, 40
    for _, j in ipairs(minetest.get_connected_players()) do
        local d = vector.distance(pos, j:get_pos())
        if d < mejor_d then
            mejor, mejor_d = j, d
        end
    end
    return mejor, mejor_d
end

-- ======================= ESTADOS DE LA FSM =======================
-- Cada funcion recibe: self, dtime, ctx = {pos, en_agua, jugador, distancia}

local ESTADOS = {}

-- 1. ESPERANDO: espera una orden; mientras tanto acompana al jugador
ESTADOS.ESPERANDO = function(self, dtime, ctx)
    if ctx.jugador and ctx.distancia > 3 then
        mover_hacia(self, ctx.jugador:get_pos(), 2, ctx.en_agua)
    else
        detener(self)
    end
end

-- 2. BUSCANDO: localiza el material solicitado
ESTADOS.BUSCANDO = function(self, dtime, ctx)
    detener(self)

    local nombres = OBJETIVOS[self.tarea.recurso]
    local bloque = buscar_bloque(ctx.pos, nombres)

    if bloque then
        self.objetivo = bloque
        cambiar_estado(self, "MOVIENDOSE")
    else
        cambiar_estado(self, "ERROR_SIN_RECURSOS",
            "No encuentro " .. self.tarea.recurso .. " cerca.")
    end
end

-- 3. MOVIENDOSE: se dirige al recurso
ESTADOS.MOVIENDOSE = function(self, dtime, ctx)
    local nombres = OBJETIVOS[self.tarea.recurso]

    -- El bloque ya no existe (alguien lo rompio): buscar otro
    if not self.objetivo or not es_objetivo(self.objetivo, nombres) then
        cambiar_estado(self, "BUSCANDO")
        return
    end

    -- Se atoro y no logra llegar
    if self.temporizador > TIEMPO_MAX_LLEGADA then
        cambiar_estado(self, "ERROR_SIN_RECURSOS", "No logro llegar al recurso.")
        return
    end

    local centro = {x = self.objetivo.x, y = self.objetivo.y, z = self.objetivo.z}
    local d = vector.distance({x = ctx.pos.x, y = ctx.pos.y + 1, z = ctx.pos.z}, centro)

    if d > 3 then
        mover_hacia(self, centro, 2, ctx.en_agua)
    else
        cambiar_estado(self, "RECOLECTANDO")
    end
end

-- 4. RECOLECTANDO: rompe bloques hasta cumplir la cantidad EXACTA solicitada
ESTADOS.RECOLECTANDO = function(self, dtime, ctx)
    detener(self)

    if self.enfriamiento > 0 then
        return
    end

    local nombres = OBJETIVOS[self.tarea.recurso]

    if not self.objetivo or not es_objetivo(self.objetivo, nombres) then
        cambiar_estado(self, "BUSCANDO")
        return
    end

    -- Cuanto puede tomar: lo que falta de la tarea, limitado por el espacio libre
    local falta = self.tarea.cantidad - self.tarea.recolectado
    local espacio = CAPACIDAD - total_items(self.inventario)

    if espacio <= 0 then
        cambiar_estado(self, "ERROR_INVENTARIO_LLENO", "Mi inventario esta lleno.")
        return
    end

    local permitido = math.min(falta, espacio)

    local lugar = {x = self.objetivo.x, y = self.objetivo.y, z = self.objetivo.z}
    local nodo = minetest.get_node(lugar)
    local drops = minetest.get_node_drops(nodo.name)
    minetest.remove_node(lugar)

    for _, item in ipairs(drops) do
        local stack = ItemStack(item)
        local nombre = stack:get_name()
        local cantidad = stack:get_count()

        local tomar = math.min(cantidad, permitido)
        if tomar > 0 then
            self.inventario[nombre] = (self.inventario[nombre] or 0) + tomar
            self.tarea.recolectado = self.tarea.recolectado + tomar
            permitido = permitido - tomar
        end

        -- Lo que sobra no se pierde: cae al suelo
        if cantidad - tomar > 0 then
            minetest.add_item(lugar, ItemStack(nombre .. " " .. (cantidad - tomar)))
        end
    end

    self.objetivo = nil
    self.enfriamiento = 0.6

    if self.tarea.recolectado >= self.tarea.cantidad then
        cambiar_estado(self, "REGRESANDO",
            "Listo, recolecte " .. self.tarea.recolectado .. ". Voy contigo.")
    elseif total_items(self.inventario) >= CAPACIDAD then
        cambiar_estado(self, "ERROR_INVENTARIO_LLENO", "Mi inventario esta lleno.")
    else
        cambiar_estado(self, "BUSCANDO")
    end
end

-- 5. REGRESANDO: vuelve con el jugador
ESTADOS.REGRESANDO = function(self, dtime, ctx)
    if not ctx.jugador then
        detener(self)
        return
    end

    if ctx.distancia > 2.5 then
        mover_hacia(self, ctx.jugador:get_pos(), 3, ctx.en_agua)
    else
        detener(self)
        cambiar_estado(self, "ENTREGANDO")
    end
end

-- 6. ENTREGANDO: pasa los materiales al jugador y vuelve a esperar
ESTADOS.ENTREGANDO = function(self, dtime, ctx)
    detener(self)
    if ctx.jugador then
        entregar_al_jugador(self, ctx.jugador)
    end
    self.tarea = nil
    self.objetivo = nil
    cambiar_estado(self, "ESPERANDO")
end

-- Estados de error y cancelacion: si lleva algo, lo entrega; si no, espera
local function salida_de_error(self, dtime, ctx)
    detener(self)
    self.objetivo = nil
    self.tarea = nil

    if next(self.inventario) then
        cambiar_estado(self, "REGRESANDO", "Te llevo lo que ya recolecte.")
    else
        cambiar_estado(self, "ESPERANDO")
    end
end

ESTADOS.ERROR_SIN_RECURSOS = salida_de_error
ESTADOS.ERROR_INVENTARIO_LLENO = salida_de_error
ESTADOS.CANCELADO = salida_de_error

-- ======================= ENTIDAD =======================

minetest.register_entity("roby:robot", {
    initial_properties = {
        visual = "mesh",
        mesh = "character.b3d",
        textures = {"character.png"},
        visual_size = {x = 1, y = 1},
        collisionbox = {-0.3, 0, -0.3, 0.3, 1.7, 0.3},
        physical = true,
        collide_with_objects = true,
        hp_max = 20,
        makes_footstep_sound = true,
    },

    on_activate = function(self, staticdata)
        self.object:set_acceleration({x = 0, y = -9.8, z = 0})
        self.object:set_nametag_attributes({
            text = "Roby",
            color = {r = 0, g = 255, b = 255}
        })

        -- Valores iniciales (cada Roby tiene sus propias tablas)
        self.estado = "ESPERANDO"
        self.tarea = nil
        self.objetivo = nil
        self.dueno = nil
        self.inventario = {}
        self.temporizador = 0
        self.enfriamiento = 0

        -- Recuperar lo guardado en el mundo
        if staticdata and staticdata ~= "" then
            local datos = minetest.deserialize(staticdata)
            if datos then
                self.inventario = datos.inventario or {}
                self.dueno = datos.dueno
                self.tarea = datos.tarea

                local estado = datos.estado
                if estado and ESTADOS[estado] then
                    -- Un estado de tarea sin tarea no tiene sentido
                    if ESTADOS_DE_TAREA[estado] and not self.tarea then
                        estado = "ESPERANDO"
                    end
                    -- La posicion del bloque objetivo ya no es fiable: volver a buscar
                    if estado == "MOVIENDOSE" or estado == "RECOLECTANDO" then
                        estado = "BUSCANDO"
                    end
                    self.estado = estado
                end

                if self.estado ~= "ESPERANDO" then
                    minetest.log("action", "[Roby] Retomo estado guardado: " .. self.estado)
                end
            end
        end

        minetest.log("action", "[Roby] ¡Estoy vivo!")
    end,

    get_staticdata = function(self)
        return minetest.serialize({
            inventario = self.inventario,
            dueno = self.dueno,
            estado = self.estado,
            tarea = self.tarea,
        })
    end,

    on_step = function(self, dtime)
        local pos = self.object:get_pos()
        local vel = self.object:get_velocity()

        -- Fisica: flotar en el agua, gravedad fuera de ella
        local nodo_actual = minetest.get_node(pos)
        local en_agua = minetest.get_item_group(nodo_actual.name, "liquid") > 0

        if en_agua then
            self.object:set_acceleration({x = 0, y = 4, z = 0})
            if vel.y > 2 then
                self.object:set_velocity({x = vel.x, y = 2, z = vel.z})
            end
        else
            self.object:set_acceleration({x = 0, y = -9.8, z = 0})
        end

        self.temporizador = self.temporizador + dtime
        self.enfriamiento = self.enfriamiento - dtime

        local jugador, distancia = jugador_de(self, pos)

        local manejador = ESTADOS[self.estado]
        if manejador then
            manejador(self, dtime, {
                pos = pos,
                en_agua = en_agua,
                jugador = jugador,
                distancia = distancia,
            })
        else
            self.estado = "ESPERANDO"
        end
    end,
})

-- ======================= COMANDOS =======================
--   /roby                              -> invoca a Roby
--   /roby recolectar <recurso> [num]   -> inicia una tarea
--   /roby cancelar                     -> cancela la tarea actual
--   /roby entregar                     -> viene a ti y te da lo que lleva
--   /roby estado                       -> muestra estado y tarea
--   /roby inventario                   -> muestra lo que lleva

-- Solo los Robys de este jugador. Los que no tienen dueno (versiones
-- anteriores) se asignan al primer jugador que les da una orden.
local function lista_robys(nombre_jugador)
    local robys = {}
    for _, ent in pairs(minetest.luaentities) do
        if ent.name == "roby:robot" then
            if ent.dueno == nil then
                ent.dueno = nombre_jugador
            end
            if ent.dueno == nombre_jugador then
                table.insert(robys, ent)
            end
        end
    end
    return robys
end

minetest.register_chatcommand("roby", {
    params = "[recolectar <recurso> [cantidad] | cancelar | entregar | estado | inventario]",
    description = "Invoca y controla a Roby",
    func = function(name, param)
        local player = minetest.get_player_by_name(name)
        if not player then
            return false, "No se encontro al jugador."
        end

        param = param:lower():gsub("^%s+", ""):gsub("%s+$", "")

        -- Sin parametros: invocar
        if param == "" then
            local pos = player:get_pos()
            pos.z = pos.z + 3
            local obj = minetest.add_entity(pos, "roby:robot")
            if obj then
                local ent = obj:get_luaentity()
                if ent then ent.dueno = name end
            end
            return true, "¡Roby ha aparecido!"
        end

        local robys = lista_robys(name)
        if #robys == 0 then
            return false, "No tienes ningun Roby. Escribe /roby para invocarlo."
        end

        -- /roby recolectar <recurso> [cantidad]
        local recurso, cantidad = param:match("^recolectar%s+(%a+)%s*(%d*)$")
        if recurso then
            if not OBJETIVOS[recurso] then
                return false, "Roby aun no sabe recolectar: " .. recurso
            end

            cantidad = tonumber(cantidad) or CANTIDAD_POR_DEFECTO
            if cantidad < 1 then cantidad = 1 end
            if cantidad > CAPACIDAD then
                cantidad = CAPACIDAD
            end

            for _, r in ipairs(robys) do
                r.tarea = {recurso = recurso, cantidad = cantidad, recolectado = 0}
                r.objetivo = nil
                cambiar_estado(r, "BUSCANDO")
            end
            return true, "Roby va a recolectar " .. cantidad .. " de " .. recurso .. "."
        end

        if param == "cancelar" or param == "seguir" then
            for _, r in ipairs(robys) do
                cambiar_estado(r, "CANCELADO", "Tarea cancelada.")
            end
            return true, "Orden de cancelar enviada."
        end

        if param == "entregar" then
            for _, r in ipairs(robys) do
                r.tarea = nil
                r.objetivo = nil
                cambiar_estado(r, "REGRESANDO")
            end
            return true, "Roby va hacia ti a entregarte lo que lleva."
        end

        if param == "estado" then
            local texto = {}
            for i, r in ipairs(robys) do
                local t = "Roby " .. i .. ": " .. tostring(r.estado)
                if r.tarea then
                    t = t .. " (" .. r.tarea.recurso .. " " ..
                        r.tarea.recolectado .. "/" .. r.tarea.cantidad .. ")"
                end
                table.insert(texto, t)
            end
            return true, table.concat(texto, " | ")
        end

        if param == "inventario" then
            local texto = {}
            for _, r in ipairs(robys) do
                for item, cant in pairs(r.inventario) do
                    table.insert(texto, item .. " x" .. cant)
                end
            end
            if #texto == 0 then
                return true, "Roby no lleva nada todavia."
            end
            return true, "Roby lleva: " .. table.concat(texto, ", ")
        end

        return false, "Comando no valido. Usa: /roby, /roby recolectar <recurso> [cantidad], /roby cancelar, /roby entregar, /roby estado o /roby inventario"
    end
})