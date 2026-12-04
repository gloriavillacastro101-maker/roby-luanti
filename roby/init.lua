
dofile(minetest.get_modpath("roby") .. "/roby.lua")

minetest.log("action", "[Roby] Mod cargado correctamente")

minetest.register_on_joinplayer(function(player)
    minetest.chat_send_player(player:get_player_name(), "[Roby] Mod cargado correctamente")
end)