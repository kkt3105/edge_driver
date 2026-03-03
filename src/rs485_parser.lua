local log = require("log")
local capabilities = require("st.capabilities")

local exports = {}
local buffer = {}

local function to_hex_string(bytes)
  local str = ""
  for i=1, #bytes do
    str = str .. string.format("%02X ", bytes[i])
  end
  return str
end

local function calculate_checksum(packet)
  local checksum = 0
  for i=1, #packet do
    checksum = checksum ~ packet[i]
  end
  return checksum
end

local function get_device_by_id(driver, id_suffix)
  local devices = driver:get_devices()
  for _, device in ipairs(devices) do
    if string.find(device.device_network_id, id_suffix, 1, true) then
      return device
    end
  end
  return nil
end

local function check_and_emit(child, cap_id, attr_name, event, raw_val)
  if not child then return end
  
  -- Cache the raw hardware state for the ACK check queue
  local hw_key = "hw_" .. cap_id .. "_" .. attr_name
  child:set_field(hw_key, raw_val, {persist = false})
  
  local current = child:get_latest_state("main", cap_id, attr_name)
  if current ~= raw_val then
    child:emit_event(event)
  end
end

local function emit_light_event(driver, device, packet)
  -- F7 0B 01 19 04 40 XX 00 YY 00 ZZ EE
  local room_idx = packet[7] >> 4
  local dev_idx = packet[7] & 0x0F
  
  if dev_idx == 0 then
    -- Bulk query response
    local light_count = #packet - 10
    for idx = 0, light_count - 1 do
      local state = packet[9 + idx] == 0x02 and "off" or "on"
      local dev_id = string.format("hyundai_light_%d_%d", room_idx, idx + 1)
      local child = get_device_by_id(driver, dev_id)
      
      if child then
        if device.preferences.debugLog then
          log.info(string.format("[PARSED] Light %d_%d: %s", room_idx, idx + 1, state))
        end
        check_and_emit(child, "switch", "switch", capabilities.switch.switch(state), state)
      end
    end
  else
    -- Single command response
    local state = packet[9] == 0x02 and "off" or "on"
    local dev_id = string.format("hyundai_light_%d_%d", room_idx, dev_idx)
    local child = get_device_by_id(driver, dev_id)
    
    if child then
      if device.preferences.debugLog then
        log.info(string.format("[PARSED] Light %d_%d: %s", room_idx, dev_idx, state))
      end
      check_and_emit(child, "switch", "switch", capabilities.switch.switch(state), state)
    end
  end
end

local function emit_ventilator_event(driver, device, packet)
  local state = packet[9] == 0x02 and "off" or "on"
  local rot_speed = packet[10]
  
  local child = get_device_by_id(driver, "hyundai_ventilator")
  if child then
    if device.preferences.debugLog then
      log.info(string.format("[PARSED] Ventilator: %s, Speed: %02X", state, rot_speed))
    end
    
    check_and_emit(child, "switch", "switch", capabilities.switch.switch(state), state)
    if rot_speed ~= 0 then
      local speed_val = "low"
      if rot_speed == 0x01 then speed_val = "low"
      elseif rot_speed == 0x03 then speed_val = "medium"
      elseif rot_speed == 0x07 then speed_val = "high"
      end
      check_and_emit(child, "airConditionerFanMode", "fanMode", capabilities.airConditionerFanMode.fanMode(speed_val), speed_val)
    end
  end
end

local function emit_thermostat_event(driver, device, packet)
  local room_idx = packet[7] & 0x0F
  
  if room_idx == 0 then
    -- Bulk query response. Each thermostat is 3 bytes (state, cur_temp, cfg_temp)
    local thermo_count = math.floor((#packet - 10) / 3)
    for idx = 0, thermo_count - 1 do
      local p_state = packet[9 + (idx * 3)]
      if p_state ~= 0x00 then
        local st_mode = p_state == 0x04 and "off" or "heat"
        local temp_cur = packet[10 + (idx * 3)]
        local temp_cfg = packet[11 + (idx * 3)]
        
        local dev_id = string.format("hyundai_thermostat_%d_1", idx + 1)
        local child = get_device_by_id(driver, dev_id)
        
        if device.preferences.debugLog then
          log.info(string.format("[PARSED] Thermostat %d: %s, Cur: %d, Set: %d", idx + 1, st_mode, temp_cur, temp_cfg))
        end
        
        if child then
          check_and_emit(child, "thermostatMode", "thermostatMode", capabilities.thermostatMode.thermostatMode(st_mode), st_mode)
          check_and_emit(child, "temperatureMeasurement", "temperature", capabilities.temperatureMeasurement.temperature({value = temp_cur, unit = "C"}), temp_cur)
          check_and_emit(child, "thermostatHeatingSetpoint", "heatingSetpoint", capabilities.thermostatHeatingSetpoint.heatingSetpoint({value = temp_cfg, unit = "C"}), temp_cfg)
        end
      end
    end
  else
    -- Single command response
    if packet[6] == 0x45 or packet[6] == 0x46 then
      local p_state = packet[9]
      local st_mode = p_state == 0x04 and "off" or "heat"
      local temp_cur = packet[10]
      local temp_cfg = packet[11]
      
      local dev_id = string.format("hyundai_thermostat_%d_1", room_idx)
      local child = get_device_by_id(driver, dev_id)
      
      if child then
        if device.preferences.debugLog then
          log.info(string.format("[PARSED] Thermostat %d: %s, Cur: %d, Set: %d", room_idx, st_mode, temp_cur, temp_cfg))
        end
        check_and_emit(child, "thermostatMode", "thermostatMode", capabilities.thermostatMode.thermostatMode(st_mode), st_mode)
        check_and_emit(child, "temperatureMeasurement", "temperature", capabilities.temperatureMeasurement.temperature({value = temp_cur, unit = "C"}), temp_cur)
        check_and_emit(child, "thermostatHeatingSetpoint", "heatingSetpoint", capabilities.thermostatHeatingSetpoint.heatingSetpoint({value = temp_cfg, unit = "C"}), temp_cfg)
      end
    end
  end
end

local function emit_outlet_event(driver, device, packet)
  local room_idx = (packet[7] & 0xF0) >> 4
  local dev_idx = packet[7] & 0x0F
  
  if dev_idx == 0 then
    -- General query for all outlets in room
    -- Packet payload has 9 bytes per outlet
    local outlet_count = math.floor((#packet - 10) / 9)
    for idx = 0, outlet_count - 1 do
      local p_state = packet[10 + (idx * 9)]
      local st_mode = p_state == 0x02 and "off" or "on"
      local child_id = string.format("hyundai_outlet_%d_%d", room_idx, idx + 1)
      local child = get_device_by_id(driver, child_id)
      
      if child then
        if device.preferences.debugLog then
          log.info(string.format("[PARSED] Outlet %d_%d: %s", room_idx, idx + 1, st_mode))
        end
        check_and_emit(child, "switch", "switch", capabilities.switch.switch(st_mode), st_mode)
      end
    end
  else
    -- Specific command response
    local p_state = packet[9]
    local st_mode = p_state == 0x02 and "off" or "on"
    local child_id = string.format("hyundai_outlet_%d_%d", room_idx, dev_idx)
    local child = get_device_by_id(driver, child_id)
    
    if child then
      if device.preferences.debugLog then
        log.info(string.format("[PARSED] Outlet %d_%d: %s", room_idx, dev_idx, st_mode))
      end
      check_and_emit(child, "switch", "switch", capabilities.switch.switch(st_mode), st_mode)
    end
  end
end

local function emit_ac_event(driver, device, packet)
  -- Wallpad returns AC indices as 0x11, 0x12, 0x13...
  -- The lower nibble equates to the room index.
  local room_idx = packet[7] & 0x0F
  local dev_idx = 1
  
  if room_idx == 0 then
    -- Typically 0x5E response, passing for now as per Python codebase
    return
  end
  
  -- Mode mappings: State (0x01=On, 0x02=Off)
  local p_state = packet[9]
  local st_power = p_state == 0x02 and "off" or "on"
  
  local temp_current = packet[10]
  local temp_config = packet[11]
  
  -- Mode mapping (0=Auto, 1=Cool, 2=Dry, 3=Fan)
  local p_mode = packet[12]
  local st_mode = "cool"
  if p_mode == 0x00 then st_mode = "auto"
  elseif p_mode == 0x01 then st_mode = "cool"
  elseif p_mode == 0x02 then st_mode = "dry"
  elseif p_mode == 0x03 then st_mode = "wind" -- Wind / FanOnly
  end
  
  -- Speed mapping (1=Auto, 2=Low, 3=Mid, 4=High)
  local p_speed = packet[13]
  local st_speed = "auto"
  if p_speed == 0x01 then st_speed = "auto"
  elseif p_speed == 0x02 then st_speed = "low"
  elseif p_speed == 0x03 then st_speed = "medium"
  elseif p_speed == 0x04 then st_speed = "high"
  end
  
  local child_id = string.format("hyundai_ac_%d_%d", room_idx, dev_idx)
  local child = get_device_by_id(driver, child_id)
  
  if child then
    if device.preferences.debugLog then
      log.info(string.format("[PARSED] AC %d_%d: Pwr=%s, Cur=%d, Cfg=%d, Mod=%s, Spd=%s", 
        room_idx, dev_idx, st_power, temp_current, temp_config, st_mode, st_speed))
    end
    
    check_and_emit(child, "switch", "switch", capabilities.switch.switch(st_power), st_power)
    check_and_emit(child, "temperatureMeasurement", "temperature", capabilities.temperatureMeasurement.temperature({value = temp_current, unit = "C"}), temp_current)
    check_and_emit(child, "thermostatCoolingSetpoint", "coolingSetpoint", capabilities.thermostatCoolingSetpoint.coolingSetpoint({value = temp_config, unit = "C"}), temp_config)
    check_and_emit(child, "airConditionerMode", "airConditionerMode", capabilities.airConditionerMode.airConditionerMode(st_mode), st_mode)
    check_and_emit(child, "airConditionerFanMode", "fanMode", capabilities.airConditionerFanMode.fanMode(st_speed), st_speed)
  end
end

local function emit_elevator_event(driver, device, packet)
  -- F7 0B/0D 01 34 XX 41 10 ...
  -- Data[3] = Movement and Call Status -> packet[9]
  -- Data[4] = Current Floor -> packet[10]
  
  local child = get_device_by_id(driver, "hyundai_elevator")
  if not child then return end
  
  -- Skip pure DEV ack packets (Type 0x04 starts at index 5)
  if #packet >= 5 and packet[5] == 0x04 then return end
  
  local packet_len = packet[2] or 0
  
  -- 1. Elevator Status (Floor display)
  -- 0x0D length packets contain Floor info at packet[10], 0x0B packets do not.
  if packet_len >= 0x0D and #packet >= 10 then
    local floor_hex = packet[10]
    local floor_str = "Idle"
    
    if floor_hex ~= 0x00 then
      if (floor_hex & 0xF0) == 0xB0 then
        -- Basement floors B1, B2, B3...
        floor_str = "B" .. tostring(floor_hex & 0x0F)
      else
        -- Ground floors (e.g. 0x11 -> "17", 0x2A -> "42" (in decimal 42), etc)
        -- The user mentioned 0x11 is strictly floor 17. Which implies the hex value *is* the decimal representation for some reason.
        -- Wait, if 0x11 is 17: In hex, 0x11 *is* mathematically 17. So they are just normal numbers.
        floor_str = tostring(floor_hex)
      end
    end
    
    if device.preferences.debugLog then
      log.info(string.format("[PARSED] Elevator Floor String: %s (Raw: %02X)", floor_str, floor_hex))
    end
  end
  
  -- 2. Elevator Call Button (Switch state)
  if #packet >= 9 then
    local call_status_hex = packet[9]
    local is_called = false
    
    -- lower 4 bits
    local call_state = call_status_hex & 0x0F
    if call_state == 0x5 or call_state == 0x6 then
      is_called = true
    end
    
    local state_str = is_called and "on" or "off"
    
    if device.preferences.debugLog then
      log.info(string.format("[PARSED] Elevator Call State: %s (Raw: %02X)", state_str, call_status_hex))
    end
    check_and_emit(child, "switch", "switch", capabilities.switch.switch(state_str), state_str)
  end
end

-- Function to handle complete packets
local function handle_packet(driver, device, packet)
  if #packet < 4 then return end
  
  local header = packet[4]
  -- We parse state responses mainly (Type 0x04)
  if header == 0x19 then
    if packet[5] == 0x04 then
      emit_light_event(driver, device, packet)
    end
  elseif header == 0x18 then
    if packet[5] == 0x04 then
      emit_thermostat_event(driver, device, packet)
    end
  elseif header == 0x1F then
    -- Outlet logic here
    if packet[5] == 0x04 then
      emit_outlet_event(driver, device, packet)
    end
  elseif header == 0x1C then
    -- Air Conditioner logic
    if packet[5] == 0x04 then
      emit_ac_event(driver, device, packet)
    end
  elseif header == 0x2B then
    if packet[5] == 0x04 then
      emit_ventilator_event(driver, device, packet)
    end
  elseif header == 0x34 then
    -- Elevator logic here (0x01 query response or 0x04 command response)
    if packet[5] == 0x01 or packet[5] == 0x04 then
      emit_elevator_event(driver, device, packet)
    end
  end
end

-- Stream processing for TCP packets
function exports.parse_bytes(driver, device, byte_str)
  -- Append bytes to buffer
  for i=1, #byte_str do
    table.insert(buffer, string.byte(byte_str:sub(i,i)))
  end
  
  local count = 0
  while count < 10 do
    count = count + 1
    
    -- Find F7 header
    local f7_idx = -1
    for i=1, #buffer do
      if buffer[i] == 0xF7 then
        f7_idx = i
        break
      end
    end
    
    if f7_idx == -1 then
      buffer = {}
      break
    end
    
    -- Strip bytes before F7
    if f7_idx > 1 then
      local new_buf = {}
      for i=f7_idx, #buffer do
        table.insert(new_buf, buffer[i])
      end
      buffer = new_buf
    end
    
    if #buffer >= 2 then
      local packet_length = buffer[2]
      if packet_length == 0 then
        buffer = {}
        break
      end
      
      if #buffer >= packet_length then
        if buffer[packet_length] == 0xEE then
          -- Extract Packet
          local packet = {}
          for i=1, packet_length do
            table.insert(packet, buffer[i])
          end
          
          -- Remove extracted packet from buffer
          local new_buf = {}
          for i=packet_length + 1, #buffer do
            table.insert(new_buf, buffer[i])
          end
          buffer = new_buf
          
          -- checksum validation
          local calc_cs = 0
          for i=1, packet_length - 2 do
            calc_cs = calc_cs ~ packet[i]
          end
          local recv_cs = packet[packet_length - 1]
          
          if calc_cs == recv_cs then
            handle_packet(driver, device, packet)
          else
            log.warn(string.format("Checksum Error: Calc=%02X, Recv=%02X", calc_cs, recv_cs))
          end
        else
          table.remove(buffer, 1) -- Remove invalid F7
        end
      else
        break -- Wait for more bytes
      end
    else
      break
    end
  end
  
  if #buffer > 200 then
    -- Failsafe overflow
    buffer = {}
  end
end

return exports
