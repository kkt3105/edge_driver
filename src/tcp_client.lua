local cosock = require("cosock")
local socket = cosock.socket
local log = require("log")
local rs485_parser = require("rs485_parser")

local exports = {}
local client_conn = nil
local is_connected = false
local reconnect_timer = nil

local function to_hex_string(bytes)
  local str = ""
  for i=1, #bytes do
    str = str .. string.format("%02X ", string.byte(bytes:sub(i,i)))
  end
  return str
end

-- Listen loop to constantly receive bytes from the RS-485 Gateway
local function receive_loop(driver, device)
  while is_connected and client_conn do
    local data, err, partial = client_conn:receive(1024)
    local received_data = data or partial
    
    if received_data and string.len(received_data) > 0 then
      if device.preferences.debugLog then
        log.info("[RX] " .. to_hex_string(received_data))
      end
      -- Send bytes to the parser
      rs485_parser.parse_bytes(driver, device, received_data)
    end
    
    if err then
      if err == "timeout" then
        -- Normal read timeout, continue loop
      else
        log.error("TCP Receive Error:", err)
        exports.disconnect(device)
        exports.schedule_reconnect(device, driver)
        break
      end
    end
  end
end

function exports.connect(device, driver)
  local ip = device.preferences.rs485IP
  local port = device.preferences.rs485Port
  
  if not ip or not port then
    log.error("IP or Port is missing, cannot connect TCP")
    return
  end
  
  if tonumber(port) == 0 then
    log.info("Port is 0. Waiting for user to configure settings...")
    return
  end
  
  if is_connected and client_conn then
    log.warn("Already connected. Skipping connection attempt.")
    return
  end
  
  -- Clear any pending timers when attempting to connect manually
  if reconnect_timer then
    device.thread:cancel_timer(reconnect_timer)
    reconnect_timer = nil
  end
  
  log.info(string.format("Attempting to connect to TCP %s:%s", ip, port))
  
  client_conn = socket.tcp()
  client_conn:settimeout(2) -- 2 seconds connection timeout
  
  local _, err = client_conn:connect(ip, port)
  
  if err then
    log.error("Failed to connect to TCP server:", err)
    if client_conn then
      client_conn:close()
      client_conn = nil
    end
    exports.schedule_reconnect(device, driver)
  else
    log.info("Successfully connected to RS485 Gateway")
    is_connected = true
    client_conn:settimeout(0.1) -- Short timeout for non-blocking read
    
    -- Start receive loop in a coroutine
    cosock.spawn(function()
      receive_loop(driver, device)
    end, "TCP Receive Loop")
  end
end

function exports.disconnect(device)
  is_connected = false
  if client_conn then
    log.info("Closing TCP connection")
    client_conn:close()
    client_conn = nil
  end
  if reconnect_timer and device then
    device.thread:cancel_timer(reconnect_timer)
    reconnect_timer = nil
  end
end

function exports.reconnect(device, driver)
  exports.disconnect(device)
  exports.connect(device, driver)
end

function exports.schedule_reconnect(device, driver)
  if reconnect_timer then
    device.thread:cancel_timer(reconnect_timer)
  end
  log.info("Scheduling TCP reconnect in 10 seconds...")
  reconnect_timer = device.thread:call_with_delay(10, function()
    exports.connect(device, driver)
  end)
end

function exports.send_bytes(device, bytes)
  if is_connected and client_conn then
    log.info("[TX] " .. to_hex_string(bytes))
    
    local _, err = client_conn:send(bytes)
    if err then
      log.error("TCP Send Error:", err)
      -- Disconnect will trigger reconnect loop
      exports.disconnect()
    else
      -- Optional TX Delay to prevent collisions on the RS-485 bus
      local tx_delay = tonumber(device.preferences.txDelay) or 100
      if tx_delay > 0 then
        socket.sleep(tx_delay / 1000.0)
      end
    end
  else
    log.warn("Cannot send, TCP is not connected")
  end
end

return exports
