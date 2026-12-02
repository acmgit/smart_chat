local sc = smart_chat
local S = sc.S
local socket = sc.socket
sc.socket = nil

sc.irc_on = minetest.settings:get_bool("smart_chat.irc_on") or false
sc.irc_channel = minetest.settings:get("smart_chat.irc_channel") or "MT_Local"
sc.irc_channel_topic = minetest.settings:get("smart_chat.irc_channel_topic") or "MT_Server_Local"
sc.servername = minetest.settings:get("smart_chat.servername") or "Local"
-- FIX 1: Standard-Timeout auf 0 (Non-Blocking), verhindert 30ms Server-Freezes!
sc.client_timeout = tonumber(minetest.settings:get("smart_chat.client_timeout")) or 0
sc.irc_automatic_reconnect = minetest.settings:get_bool("smart_chat.irc_automatic_reconnect") or false
sc.irc_automatic_reconnect_max = tonumber(minetest.settings:get("smart_chat.irc_automatic_reconnect_max")) or 5
sc.irc_channel_password = minetest.settings:get("smart_chat.channel_password") or ""
sc.irc_user_password = minetest.settings:get("smart_chat.user_password") or ""
sc.host_ip = minetest.settings:get("smart_chat.host_ip") or "localhost"
sc.host_port = tonumber(minetest.settings:get("smart_chat.host_port")) or 6667

sc.irc_running = false
sc.irc_message_count = 0
sc.irc_message = ""

local irc_on = sc.irc_on and "on" or "off"
minetest.log("action", "[MOD] " .. sc.modname .. ": Modul irc :IRC = " .. irc_on)

if sc.irc_on then
    sc.reconnect = 0

    function sc.irc_connect()
        if not sc.irc_running then
            sc.irc_running = true
            minetest.log("action", "[MOD] " .. sc.modname .. " : Module Irc: Try to connect to: "
                                            .. sc.host_ip .. ":" .. sc.host_port)
            local cl, err = assert(socket.connect(sc.host_ip, sc.host_port))
            minetest.log("action", "[MOD] " .. sc.modname .. " : Module Irc: Start connection: " .. (err or "ok"))
            sc.client = cl

            -- FIX 2: Passwort VOR NICK/USER senden (IRC-Standard) + richtigen Variablennamen nutzen
            if sc.irc_user_password ~= "" then
                local pass_line = "PASS " .. sc.irc_user_password .. sc.crlf
                err = sc.client:send(pass_line)
                minetest.log("action", "[MOD] " .. sc.modname .. " : Module Irc: PASS sent. Error: " .. (err or "ok"))
            end

            minetest.log("action", "[MOD] " .. sc.modname .. " : Module Irc: Set Nick: " .. sc.servername)
            local line = "NICK " .. sc.servername .. " " .. sc.crlf
            err = sc.client:send(line)
            minetest.log("action", "[MOD] " .. sc.modname .. " : Module Irc: " .. line .. " Error: " .. (err or "ok"))

            minetest.log("action", "Set User: " .. sc.servername .. " 0 0 " .. sc.servername)
            line = "USER " .. sc.servername .. " 0 0 " .. sc.servername .. sc.crlf
            err = sc.client:send(line)
            minetest.log("action", "[MOD] " .. sc.modname .. " : Module Irc: " .. line .. " Error: " .. (err or "ok"))

            minetest.log("action", "[MOD] " .. sc.modname .. " : Module Irc: Join Channel: " .. sc.irc_channel)
            if sc.irc_channel_password ~= "" then
                line = "JOIN " .. sc.irc_channel .. " " .. sc.irc_channel_password .. sc.crlf
            else
                line = "JOIN " .. sc.irc_channel .. sc.crlf
            end
            err = sc.client:send(line)
            minetest.log("action", "[MOD] " .. sc.modname .. " : Module Irc: " .. line .. " Error: " .. (err or "ok"))

            minetest.log("action", "[MOD] " .. sc.modname .. " : Module Irc: Set Channeltopic: "
                                            .. sc.irc_channel_topic)
            line = "TOPIC " .. sc.irc_channel .. " :" .. sc.irc_channel_topic .. sc.crlf
            err = sc.client:send(line)
            minetest.log("action", "[MOD] " .. sc.modname .. " : Module Irc: " .. line .. " Error: " .. (err or "ok"))

            -- FIX 3: Timeout erst NACH dem Verbindungsaufbau auf Non-Blocking (0) setzen!
            minetest.log("action", "[MOD] " .. sc.modname .. " : Module Irc: Set client_timeout to: "
                                            .. sc.client_timeout)
            err = sc.client:settimeout(sc.client_timeout)
            minetest.log("action", "[MOD] " .. sc.modname .. " : Module Irc: Settimeout: " .. (err or "ok"))
        else
            sc.report("SYS", "IRC is already connected.")
        end
    end

    minetest.register_on_shutdown(function()
        if sc.client ~= nil then
            minetest.log("action", "Shutdown IRC.")
            sc.client:send("QUIT" .. sc.crlf)
            sc.client:close()
            sc.client = nil
            sc.irc_running = false
        end
    end)

    sc.irc_connect()

    local timer = 0
    minetest.register_globalstep(function(dtime)
        timer = timer + dtime
        if timer >= 0.5 then
            timer = 0
            if not sc.client or not sc.irc_running then return end

            -- FIX 4: Schleife liest alle anstehenden Zeilen auf einmal aus, bis Puffer leer ("timeout")
            while true do
                local line, err = sc.client:receive("*l")
                if line ~= nil then
                    local a, e = string.find(line, "PING")
                    if a and e then
                        local ping = string.sub(line, e + 1)
                        sc.client:send("PONG" .. ping .. "\r\n")
                    else
                        if sc.check_join(line) then
                            sc.report("IRC", "*** " .. sc.get_nick_from_irc(line)
                                        .. "@IRC" .. " " .. S("join the channel."))
                        else
                            sc.irc_line = line
                            sc.receive_from_irc()
                        end
                    end
                else
                    if err ~= nil and err ~= "timeout" then
                        if err == "closed" then
                            minetest.log("action", "[MOD] " .. sc.modname .. " : Module Irc: " .. err)
                            sc.client:close()
                            sc.irc_running = false

                            if sc.irc_automatic_reconnect and (sc.reconnect < sc.irc_automatic_reconnect_max) then
                                sc.irc_connect()
                                sc.report("IRC", "*** Disconnected")
                                sc.reconnect = sc.reconnect + 1
                            elseif sc.reconnect < 1 then
                                sc.report("IRC", "*** Disconnected")
                                sc.reconnect = sc.reconnect + 1
                            end
                        end
                    end
                    break -- Schleife beenden, sobald keine Zeilen mehr im Puffer sind
                end
            end
        end
    end)
end

function sc.check_join(line)
    local _, stop = string.find(line, "JOIN", 3)
    return stop ~= nil
end

