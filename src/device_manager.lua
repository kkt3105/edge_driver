local log = require("log")
local string = require("string")
local capabilities = require("st.capabilities")

local exports = {}

local function split(s, delimiter)
  local result = {}
  for match in (s..delimiter):gmatch("(.-)"..delimiter) do
      table.insert(result, match)
  end
  return result
end

local function remove_device_by_id(driver, id_suffix)
  local devices = driver:get_devices()
  for _, child in ipairs(devices) do
    if child.device_network_id == id_suffix then
      log.info("Deleting disabled device: " .. id_suffix)
      child.thread:call_with_delay(0.5, function()
        driver:try_delete_device(child.id)
      end)
    end
  end
end

-- Function to handle creation/syncing of child devices based on Master preferences
function exports.sync_devices(driver, device)
  log.info("sync_devices invoked")
  
  -- Prevent executing for child devices
  if not string.match(device.device_network_id or "", "^hyundai_master") then
    return
  end
  
  local prefs = device.preferences
  if not prefs then return end
  
  local room_names = split(prefs.roomNames or "거실,안방,서재,작은방,주방", ",")
  local light_counts = split(prefs.lightCounts or "3,2,2,2,3", ",")
  local outlet_counts = split(prefs.outletCounts or "2,2,2,2,2", ",")
  
  -- Create Lights
  if prefs.useLight == true then
    for room_idx, room in ipairs(room_names) do
      local count = tonumber(light_counts[room_idx]) or 0
      for i = 1, count do
        local child_network_id = string.format("hyundai_light_%d_%d", room_idx, i)
        local child_device = {
          type = "LAN",
          device_network_id = child_network_id,
          label = room .. " 조명 " .. i,
          profile = "hyundai_light",
          parent_device_id = device.id,
          manufacturer = "Hyundai",
          model = "HDHN-1000",
          vendor_provided_label = "Hyundai Light"
        }
        driver:try_create_device(child_device)
      end
    end
  else
    for room_idx = 1, 10 do
      for i = 1, 10 do
        remove_device_by_id(driver, string.format("hyundai_light_%d_%d", room_idx, i))
      end
    end
  end
  
  -- Create Outlets
  if prefs.useOutlet == true then
    for room_idx, room in ipairs(room_names) do
      local count = tonumber(outlet_counts[room_idx]) or 0
      for i = 1, count do
        local child_network_id = string.format("hyundai_outlet_%d_%d", room_idx, i)
        local child_device = {
          type = "LAN",
          device_network_id = child_network_id,
          label = room .. " 콘센트 " .. i,
          profile = "hyundai_outlet",
          parent_device_id = device.id,
          manufacturer = "Hyundai",
          model = "HDHN-1000",
          vendor_provided_label = "Hyundai Outlet"
        }
        driver:try_create_device(child_device)
      end
    end
  else
    for room_idx = 1, 10 do
      for i = 1, 10 do
        remove_device_by_id(driver, string.format("hyundai_outlet_%d_%d", room_idx, i))
      end
    end
  end
  
  -- Create Thermostats
  if prefs.useHeating == true then
    local heating_count = prefs.heatingCount or 4
    for i = 1, heating_count do
      local room_name = room_names[i] or ("Room " .. i)
      local child_network_id = string.format("hyundai_thermostat_%d_1", i)
      local child_device = {
        type = "LAN",
        device_network_id = child_network_id,
        label = room_name .. " 난방",
        profile = "hyundai_thermostat",
        parent_device_id = device.id,
        manufacturer = "Hyundai",
        model = "HDHN-1000",
        vendor_provided_label = "Hyundai Thermostat"
      }
      driver:try_create_device(child_device)
    end
  else
    for i = 1, 10 do
      remove_device_by_id(driver, string.format("hyundai_thermostat_%d_1", i))
    end
  end
  
  -- Create Air Conditioners
  -- Note: AC unit mapping uses 0x11, 0x12, 0x13, 0x14 where the lower nibble is the room
  if prefs.useAircon == true then
    -- Cleanup bad DNI format from previous attempt
    for i = 2, 10 do
      remove_device_by_id(driver, string.format("hyundai_ac_1_%d", i))
    end
    
    local ac_count = prefs.airconCount or 4
    for i = 1, ac_count do
      local room_name = room_names[i] or ("Room " .. i)
      local child_network_id = string.format("hyundai_ac_%d_1", i)
      local child_device = {
        type = "LAN",
        device_network_id = child_network_id,
        label = room_name .. " 에어컨",
        profile = "hyundai_ac",
        parent_device_id = device.id,
        manufacturer = "Hyundai",
        model = "HDHN-1000",
        vendor_provided_label = "Hyundai Aircon"
      }
      driver:try_create_device(child_device)
    end
  else
    for i = 1, 10 do
      remove_device_by_id(driver, string.format("hyundai_ac_%d_1", i))
      remove_device_by_id(driver, string.format("hyundai_ac_1_%d", i))
    end
  end
  
  -- Create Ventilator (Assuming 1 for the whole house usually in living room)
  if prefs.useVentilator == true then
    local child_network_id = "hyundai_ventilator_1_1"
    local child_device = {
      type = "LAN",
      device_network_id = child_network_id,
      label = "환풍기",
      profile = "hyundai_ventilator",
      parent_device_id = device.id,
      manufacturer = "Hyundai",
      model = "HDHN-1000",
      vendor_provided_label = "Hyundai Ventilator"
    }
    driver:try_create_device(child_device)
  else
    remove_device_by_id(driver, "hyundai_ventilator_1_1")
    remove_device_by_id(driver, "hyundai_ventilator")
  end
  
  -- Create Elevator Call Button and Status Display
  if prefs.useElevator == true then
    local call_network_id = "hyundai_elevator"
    
    -- Check if it already exists
    local existing_device = false
    local devices = driver:get_devices()
    for _, child in ipairs(devices) do
      if child.device_network_id == call_network_id then
        existing_device = true
        -- Force profile update in case it was created with an old profile
        if child.profile.id ~= "hyundai_elevator" then
          log.info("Updating profile for Elevator device")
          child:try_update_metadata({profile = "hyundai_elevator"})
        end
        break
      end
    end
    
    if not existing_device then
      local call_device = {
        type = "LAN",
        device_network_id = call_network_id,
        label = "엘리베이터",
        profile = "hyundai_elevator",
        parent_device_id = device.id,
        manufacturer = "Hyundai",
        model = "HDHN-Elevator",
        vendor_provided_label = "Hyundai Elevator"
      }
      driver:try_create_device(call_device)
    end
  else
    remove_device_by_id(driver, "hyundai_elevator")
  end

  log.info("sync_devices completed")
end

return exports
