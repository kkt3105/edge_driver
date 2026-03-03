local Driver = require("st.driver")
local capabilities = require("st.capabilities")
local log = require("log")
local device_manager = require("device_manager")
local tcp_client = require("tcp_client")

local function device_added(driver, device)
  log.info(string.format("[%s] Device added", device.device_network_id))
end

local function device_init(driver, device)
  log.info(string.format("[%s] Device initialized", device.device_network_id))
  
  if string.match(device.device_network_id or "", "^hyundai_master") then
    if device.preferences.rs485IP and device.preferences.rs485Port then
      tcp_client.connect(device, driver)
    end
  else
    -- Default UI states for child devices
    if string.match(device.device_network_id or "", "^hyundai_light") or string.match(device.device_network_id or "", "^hyundai_outlet") or string.match(device.device_network_id or "", "^hyundai_ventilator") or string.match(device.device_network_id or "", "^hyundai_ac") then
      device:emit_event(capabilities.switch.switch.off())
    end
    if string.match(device.device_network_id or "", "^hyundai_ventilator") then
      device:emit_event(capabilities.airConditionerFanMode.supportedAcFanModes({"low", "medium", "high"}))
      device:emit_event(capabilities.airConditionerFanMode.fanMode("low"))
    end
    if string.match(device.device_network_id or "", "^hyundai_thermostat") then
      device:emit_event(capabilities.thermostatMode.supportedThermostatModes({"off", "heat"}))
      device:emit_event(capabilities.temperatureMeasurement.temperature({value = 22.0, unit = "C"}))
      device:emit_event(capabilities.thermostatHeatingSetpoint.heatingSetpoint({value = 22.0, unit = "C"}))
      device:emit_event(capabilities.thermostatMode.thermostatMode("off"))
    end
    if string.match(device.device_network_id or "", "^hyundai_ac") then
      device:emit_event(capabilities.airConditionerMode.supportedAcModes({"auto", "cool", "dry", "wind"}))
      device:emit_event(capabilities.airConditionerFanMode.supportedAcFanModes({"auto", "low", "medium", "high"}))
      device:emit_event(capabilities.temperatureMeasurement.temperature({value = 24.0, unit = "C"}))
      device:emit_event(capabilities.thermostatCoolingSetpoint.coolingSetpoint({value = 24.0, unit = "C"}))
      device:emit_event(capabilities.airConditionerMode.airConditionerMode("cool"))
      device:emit_event(capabilities.airConditionerFanMode.fanMode("auto"))
      device:emit_event(capabilities.switch.switch.off())
    end
    end
end

local function device_removed(driver, device)
  log.info(string.format("[%s] Device removed", device.device_network_id))
  -- Clean up TCP connections if necessary
end

local function device_info_changed(driver, device, event, args)
  log.info(string.format("[%s] Device info changed", device.device_network_id))
  if args.old_st_store.preferences then
    local old_prefs = args.old_st_store.preferences
    local new_prefs = device.preferences
    
    if new_prefs.rs485IP ~= old_prefs.rs485IP or new_prefs.rs485Port ~= old_prefs.rs485Port then
      log.info("IP/Port changed, reconnecting...")
      tcp_client.reconnect(device, driver)
    end
    
    -- Sync child devices if preferences changed
    device_manager.sync_devices(driver, device)
  end
end

local function discovery_handler(driver, _, should_continue)
  log.info("Starting Discovery")
  local master_device = {
    type = "LAN",
    device_network_id = "hyundai_master_" .. tostring(os.time()),
    label = "현대 월패드 설정",
    profile = "hyundai_wallpad_main",
    manufacturer = "Hyundai",
    model = "HDHN-1000",
    vendor_provided_label = "Hyundai Wallpad Controller"
  }
  driver:try_create_device(master_device)
  log.info("Master Device creation requested")
end

local capability_handlers = require("capability_handlers")

local driver = Driver("hyundai-wallpad-rs485", {
  supported_capabilities = {
    "switch",
    "thermostatMode",
    "thermostatHeatingSetpoint",
    "momentary",
    "refresh",
    "airConditionerFanMode"
  },
  discovery = discovery_handler,
  lifecycle_handlers = {
    added = device_added,
    init = device_init,
    removed = device_removed,
    infoChanged = device_info_changed
  },
  capability_handlers = {
    [capabilities.switch.ID] = {
      [capabilities.switch.commands.on.NAME] = function(driver, device, command)
        if string.match(device.device_network_id or "", "^hyundai_light") then
          capability_handlers.handle_light_switch(driver, device, command)
        elseif string.match(device.device_network_id or "", "^hyundai_outlet") then
          capability_handlers.handle_outlet_switch(driver, device, command)
        elseif string.match(device.device_network_id or "", "^hyundai_ventilator") then
          capability_handlers.handle_ventilator_switch(driver, device, command)
        elseif string.match(device.device_network_id or "", "^hyundai_elevator") then
          capability_handlers.handle_elevator_call(driver, device, command)
        elseif string.match(device.device_network_id or "", "^hyundai_ac") then
          capability_handlers.handle_ac_switch(driver, device, command)
        end
      end,
      [capabilities.switch.commands.off.NAME] = function(driver, device, command)
        if string.match(device.device_network_id or "", "^hyundai_light") then
          capability_handlers.handle_light_switch(driver, device, command)
        elseif string.match(device.device_network_id or "", "^hyundai_outlet") then
          capability_handlers.handle_outlet_switch(driver, device, command)
        elseif string.match(device.device_network_id or "", "^hyundai_ventilator") then
          capability_handlers.handle_ventilator_switch(driver, device, command)
        elseif string.match(device.device_network_id or "", "^hyundai_elevator") then
          capability_handlers.handle_elevator_call(driver, device, command)
        elseif string.match(device.device_network_id or "", "^hyundai_ac") then
          capability_handlers.handle_ac_switch(driver, device, command)
        end
      end
    },
    [capabilities.airConditionerFanMode.ID] = {
      [capabilities.airConditionerFanMode.commands.setFanMode.NAME] = function(driver, device, command)
        if string.match(device.device_network_id or "", "^hyundai_ventilator") then
          capability_handlers.handle_ventilator_speed(driver, device, command)
        elseif string.match(device.device_network_id or "", "^hyundai_ac") then
          capability_handlers.handle_ac_speed(driver, device, command)
        end
      end
    },
    [capabilities.thermostatMode.ID] = {
      [capabilities.thermostatMode.commands.setThermostatMode.NAME] = capability_handlers.handle_thermostat_mode
    },
    [capabilities.airConditionerMode.ID] = {
      [capabilities.airConditionerMode.commands.setAirConditionerMode.NAME] = function(driver, device, command)
        if string.match(device.device_network_id or "", "^hyundai_ac") then
          capability_handlers.handle_ac_mode(driver, device, command)
        end
      end
    },
    [capabilities.thermostatHeatingSetpoint.ID] = {
      [capabilities.thermostatHeatingSetpoint.commands.setHeatingSetpoint.NAME] = capability_handlers.handle_thermostat_setpoint
    },
    [capabilities.thermostatCoolingSetpoint.ID] = {
      [capabilities.thermostatCoolingSetpoint.commands.setCoolingSetpoint.NAME] = function(driver, device, command)
        if string.match(device.device_network_id or "", "^hyundai_ac") then
          capability_handlers.handle_ac_setpoint(driver, device, command)
        end
      end
    },
    [capabilities.momentary.ID] = {
      [capabilities.momentary.commands.push.NAME] = function(driver, device, command)
        if string.match(device.device_network_id or "", "^hyundai_elevator") then
          capability_handlers.handle_elevator_call(driver, device, command)
        end
      end
    }
  }
})

log.info("Starting Hyundai Wallpad Edge Driver")
driver:run()
