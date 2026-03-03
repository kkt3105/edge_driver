local log = require("log")
local capabilities = require("st.capabilities")
local rs485_builder = require("rs485_builder")
local tcp_client = require("tcp_client")

local exports = {}

-- Helper to extract room_index and device_index from network_id
-- e.g. "hyundai_light_1_2" -> room_index=1, device_index=2
local function extract_indices(network_id)
  local parts = {}
  for part in string.gmatch(network_id, "[^_]+") do
    table.insert(parts, part)
  end
  
  if #parts >= 4 then
    return tonumber(parts[3]), tonumber(parts[4])
  elseif #parts == 3 then
    return tonumber(parts[3]), 1
  end
  return 1, 1
end

local function get_master_device(driver, child_device)
  local parent_id = child_device.parent_device_id
  if parent_id then
    return driver:get_device_info(parent_id) or child_device
  end
  return child_device
end

local function send_with_ack(driver, device, packet_str, cap_id, attr_name, target_val, revert_event)
  local master = get_master_device(driver, device)
  
  -- Send initial packet
  tcp_client.send_bytes(master, packet_str)
  
  local retry_count = tonumber(master.preferences.packetRetry) or 2
  local delay_ms = tonumber(master.preferences.txDelay) or 100
  local interval_sec = delay_ms / 1000.0
  if interval_sec < 0.2 then interval_sec = 0.2 end -- Min 200ms ACK interval
  
  local attempts = 0
  local hw_key = "hw_" .. cap_id .. "_" .. attr_name
  
  local function verify_ack()
    attempts = attempts + 1
    local hw_state = device:get_field(hw_key)
    
    if hw_state == target_val then
      log.info(string.format("[ACK SUCCESS] %s %s became %s after %d attempt(s)", device.device_network_id, attr_name, tostring(target_val), attempts))
      return
    end
    
    if attempts <= retry_count then
      log.info(string.format("[ACK RETRY %d/%d] %s %s != %s, resending", attempts, retry_count, device.device_network_id, attr_name, tostring(target_val)))
      tcp_client.send_bytes(master, packet_str)
      device.thread:call_with_delay(interval_sec, verify_ack)
    else
      log.warn(string.format("[ACK FAILED] %s %s never became %s. Reverting UI.", device.device_network_id, attr_name, tostring(target_val)))
      if revert_event then
        device:emit_event(revert_event)
      end
    end
  end
  
  device.thread:call_with_delay(interval_sec, verify_ack)
end

---------------------------------
-- Light Handlers
---------------------------------
function exports.handle_light_switch(driver, device, command)
  local room_idx, dev_idx = extract_indices(device.device_network_id)
  local is_on = command.command == "on"
  
  log.info(string.format("Light Switch Command: Room %d, Device %d, State: %s", room_idx, dev_idx, tostring(is_on)))
  
  local cap_id = "switch"
  local attr_name = "switch"
  local target_val = is_on and "on" or "off"
  local prev_val = device:get_latest_state("main", cap_id, attr_name) or "off"
  local revert_event = capabilities.switch.switch(prev_val)
  
  local state_attr = is_on and capabilities.switch.switch.on() or capabilities.switch.switch.off()
  device:emit_event(state_attr)
  
  local packet_str = rs485_builder.build_light_command(room_idx, dev_idx, is_on)
  send_with_ack(driver, device, packet_str, cap_id, attr_name, target_val, revert_event)
end

---------------------------------
-- Outlet Handlers
---------------------------------
function exports.handle_outlet_switch(driver, device, command)
  local room_idx, dev_idx = extract_indices(device.device_network_id)
  local is_on = command.command == "on"
  
  log.info(string.format("Outlet Switch Command: Room %d, Device %d, State: %s", room_idx, dev_idx, tostring(is_on)))
  
  local cap_id = "switch"
  local attr_name = "switch"
  local target_val = is_on and "on" or "off"
  local prev_val = device:get_latest_state("main", cap_id, attr_name) or "off"
  local revert_event = capabilities.switch.switch(prev_val)
  
  local state_attr = is_on and capabilities.switch.switch.on() or capabilities.switch.switch.off()
  device:emit_event(state_attr)
  
  local packet_str = rs485_builder.build_outlet_command(room_idx, dev_idx, is_on)
  send_with_ack(driver, device, packet_str, cap_id, attr_name, target_val, revert_event)
end

---------------------------------
-- Thermostat Handlers
---------------------------------
function exports.handle_thermostat_mode(driver, device, command)
  local room_idx, _ = extract_indices(device.device_network_id)
  local mode = command.args.mode -- 'heat' or 'off' (usually mapping mapped from HA)
  local is_on = mode == "heat"
  
  log.info(string.format("Thermostat Mode Command: Room %d, Mode: %s", room_idx, mode))
  
  local cap_id = "thermostatMode"
  local attr_name = "thermostatMode"
  local target_val = mode
  local prev_val = device:get_latest_state("main", cap_id, attr_name) or "off"
  local revert_event = capabilities.thermostatMode.thermostatMode(prev_val)
  
  device:emit_event(capabilities.thermostatMode.thermostatMode(mode))
  
  local packet_str = rs485_builder.build_thermostat_state_command(room_idx, is_on)
  send_with_ack(driver, device, packet_str, cap_id, attr_name, target_val, revert_event)
end

function exports.handle_thermostat_setpoint(driver, device, command)
  local room_idx, _ = extract_indices(device.device_network_id)
  local temp = command.args.setpoint
  
  log.info(string.format("Thermostat Setpoint Command: Room %d, Temp: %f", room_idx, temp))
  
  local cap_id = "thermostatHeatingSetpoint"
  local attr_name = "heatingSetpoint"
  local target_val = temp
  local prev_val = device:get_latest_state("main", cap_id, attr_name) or 24.0
  local revert_event = capabilities.thermostatHeatingSetpoint.heatingSetpoint({value = prev_val, unit = "C"})
  
  device:emit_event(capabilities.thermostatHeatingSetpoint.heatingSetpoint({value = temp, unit = "C"}))
  
  local packet_str = rs485_builder.build_thermostat_temp_command(room_idx, math.floor(temp))
  send_with_ack(driver, device, packet_str, cap_id, attr_name, target_val, revert_event)
end

---------------------------------
-- Ventilator Handlers
---------------------------------
function exports.handle_ventilator_switch(driver, device, command)
  local is_on = command.command == "on"
  log.info("Ventilator Switch Command: " .. tostring(is_on))
  
  local cap_id = "switch"
  local attr_name = "switch"
  local target_val = is_on and "on" or "off"
  local prev_val = device:get_latest_state("main", cap_id, attr_name) or "off"
  local revert_event = capabilities.switch.switch(prev_val)
  
  local state_attr = is_on and capabilities.switch.switch.on() or capabilities.switch.switch.off()
  device:emit_event(state_attr)
  
  local packet_str = rs485_builder.build_ventilator_state_command(is_on)
  send_with_ack(driver, device, packet_str, cap_id, attr_name, target_val, revert_event)
end

function exports.handle_ventilator_speed(driver, device, command)
  local speed_str = command.args.fanMode or "low"
  log.info("Ventilator Fan Speed Command: " .. speed_str)
  
  local speed_mapped = 1
  if speed_str == "medium" then speed_mapped = 2
  elseif speed_str == "high" then speed_mapped = 3
  end
  
  local cap_id = "airConditionerFanMode"
  local attr_name = "fanMode"
  local target_val = speed_str
  local prev_val = device:get_latest_state("main", cap_id, attr_name) or "low"
  local revert_event = capabilities.airConditionerFanMode.fanMode(prev_val)
  
  device:emit_event(capabilities.airConditionerFanMode.fanMode(speed_str))
  
  local packet_str = rs485_builder.build_ventilator_speed_command(speed_mapped)
  send_with_ack(driver, device, packet_str, cap_id, attr_name, target_val, revert_event)
end

---------------------------------
-- Air Conditioner Handlers
---------------------------------
function exports.handle_ac_switch(driver, device, command)
  local room_idx, dev_idx = extract_indices(device.device_network_id)
  local is_on = command.command == "on"
  
  log.info(string.format("AC Switch Command: Room %d, Device %d, State: %s", room_idx, dev_idx, tostring(is_on)))
  
  local cap_id = "switch"
  local attr_name = "switch"
  local target_val = is_on and "on" or "off"
  local prev_val = device:get_latest_state("main", cap_id, attr_name) or "off"
  local revert_event = capabilities.switch.switch(prev_val)
  
  local state_attr = is_on and capabilities.switch.switch.on() or capabilities.switch.switch.off()
  device:emit_event(state_attr)
  
  local packet_str = rs485_builder.build_ac_state_command(room_idx, dev_idx, is_on)
  send_with_ack(driver, device, packet_str, cap_id, attr_name, target_val, revert_event)
end

function exports.handle_ac_mode(driver, device, command)
  local room_idx, dev_idx = extract_indices(device.device_network_id)
  local mode = command.args.mode
  log.info(string.format("AC Mode Command: Room %d, Device %d, Mode: %s", room_idx, dev_idx, mode))
  
  local cap_id = "airConditionerMode"
  local attr_name = "airConditionerMode"
  local target_val = mode
  local prev_val = device:get_latest_state("main", cap_id, attr_name) or "cool"
  local revert_event = capabilities.airConditionerMode.airConditionerMode(prev_val)
  
  device:emit_event(capabilities.airConditionerMode.airConditionerMode(mode))
  
  local packet_str = rs485_builder.build_ac_mode_command(room_idx, dev_idx, mode)
  send_with_ack(driver, device, packet_str, cap_id, attr_name, target_val, revert_event)
end

function exports.handle_ac_speed(driver, device, command)
  local room_idx, dev_idx = extract_indices(device.device_network_id)
  local speed = command.args.fanMode
  log.info(string.format("AC Fan Speed Command: Room %d, Device %d, Speed: %s", room_idx, dev_idx, speed))
  
  local cap_id = "airConditionerFanMode"
  local attr_name = "fanMode"
  local target_val = speed
  local prev_val = device:get_latest_state("main", cap_id, attr_name) or "auto"
  local revert_event = capabilities.airConditionerFanMode.fanMode(prev_val)
  
  device:emit_event(capabilities.airConditionerFanMode.fanMode(speed))
  
  local packet_str = rs485_builder.build_ac_speed_command(room_idx, dev_idx, speed)
  send_with_ack(driver, device, packet_str, cap_id, attr_name, target_val, revert_event)
end

function exports.handle_ac_setpoint(driver, device, command)
  local room_idx, dev_idx = extract_indices(device.device_network_id)
  local temp = command.args.setpoint
  log.info(string.format("AC Setpoint Command: Room %d, Device %d, Temp: %f", room_idx, dev_idx, temp))
  
  local cap_id = "thermostatCoolingSetpoint"
  local attr_name = "coolingSetpoint"
  local target_val = temp
  local prev_val = device:get_latest_state("main", cap_id, attr_name) or 24.0
  local revert_event = capabilities.thermostatCoolingSetpoint.coolingSetpoint({value = prev_val, unit = "C"})
  
  device:emit_event(capabilities.thermostatCoolingSetpoint.coolingSetpoint({value = temp, unit = "C"}))
  
  local packet_str = rs485_builder.build_ac_temp_command(room_idx, dev_idx, math.floor(temp))
  send_with_ack(driver, device, packet_str, cap_id, attr_name, target_val, revert_event)
end

---------------------------------
-- Elevator Handlers
---------------------------------
function exports.handle_elevator_call(driver, device, command)
  if command.command == "push" then
    log.info("Elevator Push Command - triggering Custom Payload")
    local payload = device.preferences.customPayload
    if payload and payload ~= "" then
      local packet = {}
      for hex in string.gmatch(payload, "%S+") do
        table.insert(packet, tonumber(hex, 16))
      end
      if #packet > 0 then
        local packet_str = string.char(table.unpack(packet))
        local master = get_master_device(driver, device)
        tcp_client.send_bytes(master, packet_str)
        log.info("Sent Custom Payload: " .. payload)
      end
    else
      log.info("No Custom Payload defined.")
    end
    return
  end

  local is_on = command.command == "on"
  log.info("Elevator Call Command: " .. tostring(is_on))
  
  if is_on then
    local packet_str = rs485_builder.build_elevator_call_down()
    local master = get_master_device(driver, device)
    
    tcp_client.send_bytes(master, packet_str)
    device.thread:call_with_delay(1.0, function()
      log.info("Elevator Call Command: Retry 1")
      tcp_client.send_bytes(master, packet_str)
    end)
    
    device.thread:call_with_delay(2.0, function()
      log.info("Elevator Call Command: Retry 2")
      tcp_client.send_bytes(master, packet_str)
    end)

    device.thread:call_with_delay(3.0, function()
      log.info("Elevator Call Command: Retry 3")
      tcp_client.send_bytes(master, packet_str)
    end)

    device.thread:call_with_delay(4.0, function()
      log.info("Elevator Call Command: Retry 4")
      tcp_client.send_bytes(master, packet_str)
    end)

    device.thread:call_with_delay(5.0, function()
      log.info("Elevator Call Command: Retry 5 (last)")
      tcp_client.send_bytes(master, packet_str)
    end)
  else
    log.info("Elevator Call Off Commanded (typically ignored by hardware, updating UI)")
  end
  
  -- Optimistically update UI state
  local state_attr = is_on and capabilities.switch.switch.on() or capabilities.switch.switch.off()
  device:emit_event(state_attr)
end

return exports
