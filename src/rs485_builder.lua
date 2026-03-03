local log = require("log")
local math = require("math")

local exports = {}

-- Utility to calculate XOR Checksum
local function calculate_checksum(packet)
  local checksum = 0
  for i=1, #packet do
    checksum = checksum ~ packet[i]
  end
  return checksum
end

-- Convert Lua table of bytes to a string for TCP send
local function to_byte_string(packet)
  local str = ""
  for i=1, #packet do
    str = str .. string.char(packet[i])
  end
  return str
end

-- Light Set State Packet
-- Python: F7 0B 01 19 02 40 XX YY 00 ZZ EE
-- XX = (RoomIdx << 4) + DevIdx
-- YY = 01 (ON) / 02 (OFF)
function exports.build_light_command(room_index, device_index, is_on)
  local packet = {0xF7, 0x0B, 0x01, 0x19, 0x02, 0x40}
  local xx = (room_index << 4) | device_index
  table.insert(packet, xx)
  
  local yy = is_on and 0x01 or 0x02
  table.insert(packet, yy)
  table.insert(packet, 0x00)
  
  local checksum = calculate_checksum(packet)
  table.insert(packet, checksum)
  table.insert(packet, 0xEE)
  
  return to_byte_string(packet)
end

-- Outlet Set State Packet
-- Python: F7 0B 01 1F 02 40 XX YY 00 ZZ EE
function exports.build_outlet_command(room_index, device_index, is_on)
  local packet = {0xF7, 0x0B, 0x01, 0x1F, 0x02, 0x40}
  local xx = (room_index << 4) | device_index
  table.insert(packet, xx)
  
  local yy = is_on and 0x01 or 0x02
  table.insert(packet, yy)
  table.insert(packet, 0x00)
  
  local checksum = calculate_checksum(packet)
  table.insert(packet, checksum)
  table.insert(packet, 0xEE)
  
  return to_byte_string(packet)
end

-- Thermostat Set State Packet
-- Python: F7 0B 01 18 02 46 XX YY 00 ZZ EE
-- XX = 0x10 + RoomIdx
-- YY = 0x01 (ON) / 0x04 (OFF)
function exports.build_thermostat_state_command(room_index, is_on)
  local packet = {0xF7, 0x0B, 0x01, 0x18, 0x02, 0x46}
  local xx = 0x10 + (room_index & 0x0F)
  table.insert(packet, xx)
  
  local yy = is_on and 0x01 or 0x04
  table.insert(packet, yy)
  table.insert(packet, 0x00)
  
  local checksum = calculate_checksum(packet)
  table.insert(packet, checksum)
  table.insert(packet, 0xEE)
  
  return to_byte_string(packet)
end

-- Thermostat Set Temperature Packet
function exports.build_thermostat_temp_command(room_index, temperature)
  local packet = {0xF7, 0x0B, 0x01, 0x18, 0x02, 0x45}
  local xx = 0x10 + (room_index & 0x0F)
  table.insert(packet, xx)
  
  table.insert(packet, temperature & 0xFF)
  table.insert(packet, 0x00)
  
  local checksum = calculate_checksum(packet)
  table.insert(packet, checksum)
  table.insert(packet, 0xEE)
  
  return to_byte_string(packet)
end

-- Ventilator Set State Packet
-- F7 0B 01 2B 02 40 11 XX 00 YY EE (XX: 0x01=On, 0x02=Off)
function exports.build_ventilator_state_command(is_on)
  local packet = {0xF7, 0x0B, 0x01, 0x2B, 0x02, 0x40, 0x11}
  local xx = is_on and 0x01 or 0x02
  table.insert(packet, xx)
  table.insert(packet, 0x00)
  
  local checksum = calculate_checksum(packet)
  table.insert(packet, checksum)
  table.insert(packet, 0xEE)
  
  return to_byte_string(packet)
end

-- Ventilator Set Rotation Speed Packet
-- F7 0B 01 2B 02 42 11 XX 00 YY EE (XX: 0x01=Low, 0x03=Mid, 0x07=High)
function exports.build_ventilator_speed_command(speed)
  local packet = {0xF7, 0x0B, 0x01, 0x2B, 0x02, 0x42, 0x11}
  local xx = speed == 1 and 0x01 or (speed == 2 and 0x03 or 0x07)
  table.insert(packet, xx)
  table.insert(packet, 0x00)
  
  local checksum = calculate_checksum(packet)
  table.insert(packet, checksum)
  table.insert(packet, 0xEE)
  
  return to_byte_string(packet)
end

---------------------------------
-- Air Conditioner Set State Packet
-- F7 0B 01 1C 02 40 XX YY 00 ZZ EE
-- XX = (RoomIdx << 4) + DevIdx
-- YY = 0x01 (ON) / 0x02 (OFF)
function exports.build_ac_state_command(room_index, device_index, is_on)
  local packet = {0xF7, 0x0B, 0x01, 0x1C, 0x02, 0x40}
  -- AC uses 0x11 for Room 1, 0x12 for Room 2, etc. (0x10 + room_index)
  local xx = 0x10 + room_index
  table.insert(packet, xx)
  
  local yy = is_on and 0x01 or 0x02
  table.insert(packet, yy)
  table.insert(packet, 0x00)
  
  local checksum = calculate_checksum(packet)
  table.insert(packet, checksum)
  table.insert(packet, 0xEE)
  
  return to_byte_string(packet)
end

-- Air Conditioner Set Temperature Packet
-- F7 0B 01 1C 02 45 XX YY 00 ZZ EE
function exports.build_ac_temp_command(room_index, device_index, temperature)
  local packet = {0xF7, 0x0B, 0x01, 0x1C, 0x02, 0x45}
  local xx = 0x10 + room_index
  table.insert(packet, xx)
  
  table.insert(packet, temperature & 0xFF)
  table.insert(packet, 0x00)
  
  local checksum = calculate_checksum(packet)
  table.insert(packet, checksum)
  table.insert(packet, 0xEE)
  
  return to_byte_string(packet)
end

-- Air Conditioner Set Mode Packet
-- F7 0B 01 1C 02 5C XX YY 00 ZZ EE
-- YY = 0x0=Auto, 0x01=Cool, 0x02=Dry, 0x03=Fan
function exports.build_ac_mode_command(room_index, device_index, mode)
  local packet = {0xF7, 0x0B, 0x01, 0x1C, 0x02, 0x5C}
  local xx = 0x10 + room_index
  table.insert(packet, xx)
  
  local yy = 0x00 -- Auto
  if mode == "cool" then yy = 0x01
  elseif mode == "dry" then yy = 0x02
  elseif mode == "fanOnly" or mode == "wind" then yy = 0x03
  end
  table.insert(packet, yy)
  table.insert(packet, 0x00)
  
  local checksum = calculate_checksum(packet)
  table.insert(packet, checksum)
  table.insert(packet, 0xEE)
  
  return to_byte_string(packet)
end

-- Air Conditioner Set Fan Speed Packet
-- F7 0B 01 1C 02 5D XX YY 00 ZZ EE
-- YY = 0x01=Auto, 0x02=Low, 0x03=Mid, 0x04=High
function exports.build_ac_speed_command(room_index, device_index, speed)
  local packet = {0xF7, 0x0B, 0x01, 0x1C, 0x02, 0x5D}
  local xx = 0x10 + room_index
  table.insert(packet, xx)
  
  local yy = 0x01 -- Auto
  if speed == "low" then yy = 0x02
  elseif speed == "medium" then yy = 0x03
  elseif speed == "high" then yy = 0x04
  end
  table.insert(packet, yy)
  table.insert(packet, 0x00)
  
  local checksum = calculate_checksum(packet)
  table.insert(packet, checksum)
  table.insert(packet, 0xEE)
  
  return to_byte_string(packet)
end


-- Elevator Call Down
function exports.build_elevator_call_down()
  local packet = {0xF7, 0x0B, 0x01, 0x34, 0x04, 0x41, 0x10, 0x00, 0x06}

  local checksum = calculate_checksum(packet)
  table.insert(packet, checksum)
  table.insert(packet, 0xEE)
  
  return to_byte_string(packet)
end

return exports
