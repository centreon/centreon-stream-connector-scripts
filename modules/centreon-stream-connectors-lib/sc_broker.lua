#!/usr/bin/lua

--- 
-- Module with Centreon broker related methods for easier usage
-- @module sc_broker
-- @alias sc_broker

local sc_broker = {}

local sc_database = require("centreon-stream-connectors-lib.sc_database")

local ScBroker = {}

function sc_broker.new(sc_logger, params, sc_common, sc_trigger)
  local self = {}

  -- the sc_logger module is required here because the sc_logger parameter hides it
  self.sc_logger = sc_logger or require("centreon-stream-connectors-lib.sc_logger").new()

  self.params = params
  self.sc_common = sc_common
  self.sc_trigger = sc_trigger

  setmetatable(self, { __index = ScBroker })

  if (self.params.enable_broker_cache_db_fallback == 1) then
    self:init_broker_cache_db_fallback()
  end

  return self
end

--- init_broker_cache_db_fallback: prepare everything needed to search information in the database when the broker cache doesn't have it
-- open the database connection and build the type mapping used to convert database values.
-- enable_broker_cache_db_fallback is set to 0 if the database configuration is invalid
function ScBroker:init_broker_cache_db_fallback()
  local db_params = {
    db_user = self.params["sc_broker.db_fallback.db_user"],
    db_password = self.params["sc_broker.db_fallback.db_password"],
    db_port = self.params["sc_broker.db_fallback.db_port"],
    db_name = self.params["sc_broker.db_fallback.db_name"],
    db_address = self.params["sc_broker.db_fallback.db_address"],
  }

  self.sc_database = sc_database.new("mysql", self.sc_common, self.sc_logger, self.sc_trigger, self.params, db_params)

  local used_db_params = (self.sc_database and self.sc_database.database_backend.db_params) or db_params
  local trigger_data = {
    db_name = used_db_params.db_name,
    db_user = used_db_params.db_user,
    db_address = used_db_params.db_address,
    db_port = used_db_params.db_port
  }

  if not self.sc_database or not self.sc_database.database_backend.is_configuration_valid then
    self.sc_logger:error("[sc_broker:init_broker_cache_db_fallback]: Your database access parameters configuration is invalid and you have enabled the enable_broker_cache_db_fallback."
      .. " This option is going to be automatically disabled until you fix your stream connector configuration. You will have to restart your broker once done.")
    -- we disable broker cache db fallback if db config is invalid to avoid spamming the log file each time we try to check in the db
    self.params.enable_broker_cache_db_fallback = 0
    trigger_data.reason = "invalid_configuration"
    self.sc_trigger:run_trigger("sc_broker:init_broker_cache_db_fallback", "on-fail", trigger_data)
    return
  end

  if not self.sc_database:open_connection() then
    self.sc_logger:error("[sc_broker:init_broker_cache_db_fallback]: Couldn't open database connection that is needed since you have enabled the enable_broker_cache_db_fallback parameter."
      .. " A new attempt is going to be done each time the stream connector needs it.")
    trigger_data.reason = "connection_failed"
    self.sc_trigger:run_trigger("sc_broker:init_broker_cache_db_fallback", "on-fail", trigger_data)
  else
    self.sc_logger:debug("[sc_broker:init_broker_cache_db_fallback]: Connection to database has been done")
    self.sc_trigger:run_trigger("sc_broker:init_broker_cache_db_fallback", "on-success", trigger_data)
  end

  self:build_broker_cache_fields_types()
end

--- build_broker_cache_fields_types: build the type mapping used to convert database values
-- when using cache db fallback, we need to return the same data type than what broker do
-- since the sql query only return strings, we need to state which fields need to be converted and how.
-- every field that is not listed is a string
function ScBroker:build_broker_cache_fields_types()
  local broker_cache_types = {
    host = {
      boolean = {
        "acknowledged", "active_checks", "check_freshness", "checked", "default_active_checks",
        "default_event_handler_enabled", "default_flap_detection", "default_notify", "default_passive_checks",
        "enabled", "event_handler_enabled", "flap_detection", "flap_detection_on_down",
        "flap_detection_on_unreachable", "flap_detection_on_up", "flapping", "no_more_notification", "notify",
        "notify_on_down", "notify_on_downtime", "notify_on_flapping", "notify_on_recovery", "notify_on_unreachable",
        "obsess_over_host", "passive_checks", "retain_nonstatus_information", "retain_status_information",
        "should_be_scheduled", "stalk_on_down", "stalk_on_unreachable", "stalk_on_up"
      },
      number = {
        "acknowledgement_type", "check_attempt", "check_interval", "check_type", "execution_time",
        "first_notification_delay", "freshness_threshold", "high_flap_threshold", "host_id", "instance_id",
        "last_check_value", "last_hard_state", "last_hard_state_change", "last_state_change", "last_time_down",
        "last_time_up", "last_update", "latency", "low_flap_threshold", "max_check_attempts", "next_check",
        "notification_interval", "notification_number", "percent_state_change", "retry_interval",
        "scheduled_downtime_depth", "state", "state_type"
      }
    },
    service = {
      boolean = {
        "acknowledged", "active_checks", "check_freshness", "checked", "default_active_checks",
        "default_event_handler_enabled", "default_flap_detection", "default_notify", "default_passive_checks",
        "enabled", "event_handler_enabled", "flap_detection", "flap_detection_on_critical", "flap_detection_on_ok",
        "flap_detection_on_unknown", "flap_detection_on_warning", "flapping", "no_more_notifications", "notify",
        "notify_on_critical", "notify_on_downtime", "notify_on_flapping", "notify_on_recovery", "notify_on_unknown",
        "notify_on_warning", "obsess_over_service", "passive_checks", "retain_nonstatus_information",
        "retain_status_information", "should_be_scheduled", "stalk_on_critical", "stalk_on_ok", "stalk_on_unknown",
        "stalk_on_warning", "volatile"
      },
      number = {
        "acknowledgement_type", "check_attempt", "check_interval", "check_type", "execution_time",
        "first_notification_delay", "freshness_threshold", "high_flap_threshold", "host_id", "last_check",
        "last_hard_state", "last_hard_state_change", "last_state_change", "last_time_critical", "last_time_ok",
        "last_update", "latency", "low_flap_threshold", "max_check_attempts", "next_check", "notification_interval",
        "notification_number", "percent_state_change", "retry_interval", "scheduled_downtime_depth", "service_id",
        "state", "state_type"
      }
    }
  }

  -- turn the lists into { field_name = "boolean"|"number" } lookup tables
  self.broker_cache_fields_types = {}

  for object_type, types in pairs(broker_cache_types) do
    self.broker_cache_fields_types[object_type] = {}

    for value_type, fields in pairs(types) do
      for _, field in ipairs(fields) do
        self.broker_cache_fields_types[object_type][field] = value_type
      end
    end
  end
end

--- convert_db_row: give database values the same type as the ones returned by the broker cache
-- @param row (table) a row returned by sc_database:execute() (all values are strings)
-- @param object_type (string) the type of object (host or service), must be a key of self.broker_cache_fields_types
-- @return row (table) the same row with booleans and numbers converted
function ScBroker:convert_db_row(row, object_type)
  local field_types = self.broker_cache_fields_types[object_type]

  for field, value in pairs(row) do
    if field_types[field] == "boolean" then
      row[field] = (value == "1" or value == 1)
    elseif field_types[field] == "number" then
      row[field] = tonumber(value)
    end
  end

  return row
end

--- get_host_all_infos: retrieve all informations from a host
-- @param host_id (number)
-- @return false (boolean) if host_id isn't valid or no information were found in broker cache
-- @return host_info (table) all the informations from the host
function ScBroker:get_host_all_infos(host_id)
  -- return because host_id isn't valid
  if host_id == nil or host_id == "" then
    self.sc_logger:warning("[sc_broker:get_host_all_infos]: host id is nil")
    return false
  end
  
  -- get host information from broker cache
  local host_info = broker_cache:get_host(host_id)

  -- return false only if no host information were found in broker cache
  if not host_info and self.params.enable_broker_cache_db_fallback ~= 1 then
    self.sc_logger:warning("[sc_broker:get_host_all_infos]: No host information found for host_id:  " .. tostring(host_id) .. ". Restarting centengine should fix this.")  
    self.sc_trigger:run_trigger("sc_broker:get_host_all_infos", "on-cache-miss", { host_id = host_id })
    return false
  elseif not host_info and self.params.enable_broker_cache_db_fallback == 1 then
    self.sc_logger:debug("[sc_broker:get_host_all_infos]: No host informatin found for host_id: " .. tostring(host_id) .. ". enable_broker_cache_db_fallback is enabled, trying to get information from the database...")
    local escaped_host_id = self.sc_database:escape(tonumber(host_id))

    if not escaped_host_id then
      self.sc_logger:error("[sc_broker:get_host_all_infos]: couldn't escape host_id: " .. tostring(host_id) .. ". Can't search host information in the database")
      return false
    end

    -- need to make sure that we have the exact same index names than what is returned by broker cache
    local query = [[
      SELECT acknowledged,
        acknowledgement_type,
        action_url,
        active_checks,
        address,
        alias,
        check_attempt,
        check_command,
        check_freshness,
        check_interval,
        check_period,
        check_type,
        checked,
        default_active_checks,
        default_event_handler_enabled,
        default_flap_detection,
        default_notify,
        default_passive_checks,
        display_name,
        enabled,
        event_handler,
        event_handler_enabled,
        execution_time,
        first_notification_delay,
        flap_detection,
        flap_detection_on_down,
        flap_detection_on_unreachable,
        flap_detection_on_up,
        flapping,
        freshness_threshold,
        high_flap_threshold,
        host_id,
        icon_image,
        icon_image_alt,
        instance_id,
        last_check AS last_check_value,
        last_hard_state,
        last_hard_state_change,
        last_state_change,
        last_time_down,
        last_time_up,
        last_update,
        latency,
        low_flap_threshold,
        max_check_attempts,
        name,
        next_check,
        no_more_notifications AS no_more_notification,
        notes,
        notes_url,
        notification_interval,
        notification_number,
        notification_period,
        notify,
        notify_on_down,
        notify_on_downtime,
        notify_on_flapping,
        notify_on_recovery,
        notify_on_unreachable,
        obsess_over_host,
        output,
        passive_checks,
        percent_state_change,
        perfdata,
        retain_nonstatus_information,
        retain_status_information,
        retry_interval,
        scheduled_downtime_depth,
        should_be_scheduled,
        stalk_on_down,
        stalk_on_unreachable,
        stalk_on_up,
        state,
        state_type,
        statusmap_image,
        timezone
      FROM hosts
      WHERE host_id = ]] .. escaped_host_id .. " LIMIT 1"
    
    local result = self.sc_database:execute(query)
    self.sc_trigger:run_trigger("sc_broker:get_host_all_infos", "on-db-fallback", { host_id = host_id, sc_database = self.sc_database, query = query, result = result })

    if not result then
      self.sc_logger:error("[sc_broker:get_host_all_infos]: couldn't get host " .. escaped_host_id .. " in the database")
      return false
    end

    host_info = result[1]

    if not host_info then
      self.sc_logger:warning("[sc_broker:get_host_all_infos]: No host information found for host_id: " .. tostring(host_id)
        .. " in the broker cache nor in the database.")
      return false
    end

    host_info = self:convert_db_row(host_info, "host")
  end

  return host_info
end

--- get_service_all_infos: retrieve informations from a service
-- @param host_id (number) the id of the host
-- @param service_id (number) the id of the service
-- @return false (boolean) if host id or service id aren't valid
-- @return service (table) all the informations from the service
function ScBroker:get_service_all_infos(host_id, service_id)
  -- return because host_id or service_id isn't valid
  if host_id == nil or host_id == "" or service_id == nil or service_id == "" then
    self.sc_logger:warning("[sc_broker:get_service_all_infos]: host id or service id is nil")
    return false
  end
  
  -- get service information from broker cache
  local service_info = broker_cache:get_service(host_id, service_id)

  -- return false only if no service information were found in broker cache
  if not service_info and self.params.enable_broker_cache_db_fallback ~= 1 then
    self.sc_logger:warning("[sc_broker:get_service_all_infos]: No service information found for host_id:  " .. tostring(host_id)
      .. " and service_id: " .. tostring(service_id) .. ". Restarting centengine should fix this.")
    self.sc_trigger:run_trigger("sc_broker:get_service_all_infos", "on-cache-miss", { host_id = host_id, service_id = service_id })
    return false
  elseif not service_info and self.params.enable_broker_cache_db_fallback == 1 then
    self.sc_logger:debug("[sc_broker:get_service_all_infos]: No service information found for host_id: " .. tostring(host_id)
      .. " and service_id: " .. tostring(service_id) .. ". enable_broker_cache_db_fallback is enabled, trying to get information from the database...")
    local escaped_host_id = self.sc_database:escape(tonumber(host_id))
    local escaped_service_id = self.sc_database:escape(tonumber(service_id))

    if not escaped_host_id or not escaped_service_id then
      self.sc_logger:error("[sc_broker:get_service_all_infos]: couldn't escape host_id: " .. tostring(host_id) .. " or service_id: " .. tostring(service_id)
        .. ". Can't search service information in the database")
      return false
    end

    -- need to make sure that we have the exact same index names than what is returned by broker cache
    local query = [[
      SELECT acknowledged,
        acknowledgement_type,
        action_url,
        active_checks,
        check_attempt,
        check_command,
        check_freshness,
        check_interval,
        check_period,
        check_type,
        checked,
        default_active_checks,
        default_event_handler_enabled,
        default_flap_detection,
        default_notify,
        default_passive_checks,
        description,
        display_name,
        enabled,
        event_handler,
        event_handler_enabled,
        execution_time,
        first_notification_delay,
        flap_detection,
        flap_detection_on_critical,
        flap_detection_on_ok,
        flap_detection_on_unknown,
        flap_detection_on_warning,
        flapping,
        freshness_threshold,
        high_flap_threshold,
        host_id,
        icon_image,
        icon_image_alt,
        last_check,
        last_hard_state,
        last_hard_state_change,
        last_state_change,
        last_time_critical,
        last_time_ok,
        last_update,
        latency,
        low_flap_threshold,
        max_check_attempts,
        next_check,
        no_more_notifications,
        notes,
        notes_url,
        notification_interval,
        notification_number,
        notification_period,
        notify,
        notify_on_critical,
        notify_on_downtime,
        notify_on_flapping,
        notify_on_recovery,
        notify_on_unknown,
        notify_on_warning,
        obsess_over_service,
        output,
        passive_checks,
        percent_state_change,
        perfdata,
        retain_nonstatus_information,
        retain_status_information,
        retry_interval,
        scheduled_downtime_depth,
        service_id,
        should_be_scheduled,
        stalk_on_critical,
        stalk_on_ok,
        stalk_on_unknown,
        stalk_on_warning,
        state,
        state_type,
        volatile
      FROM services
      WHERE host_id = ]] .. escaped_host_id .. " AND service_id = " .. escaped_service_id .. " LIMIT 1"

    local result = self.sc_database:execute(query)
    self.sc_trigger:run_trigger("sc_broker:get_service_all_infos", "on-db-fallback", { host_id = host_id, service_id = service_id, sc_database = self.sc_database, query = query, result = result })

    if not result then
      self.sc_logger:error("[sc_broker:get_service_all_infos]: couldn't get service with host_id: " .. escaped_host_id
        .. " and service_id: " .. escaped_service_id .. " from the database")
      return false
    end

    service_info = result[1]

    if not service_info then
      self.sc_logger:warning("[sc_broker:get_service_all_infos]: No service information found for host_id: " .. tostring(host_id)
        .. " and service_id: " .. tostring(service_id) .. " in the broker cache nor in the database.")
      return false
    end

    service_info = self:convert_db_row(service_info, "service")
  end

  return service_info
end

--- get_host_infos: retrieve the the desired host informations
-- @param host_id (number)
-- @param info (string|table) the name of the wanted host parameter or a table of all wanted host parameters
-- @return false (boolean) if host_id is nil or empty 
-- @return host (any) a table of all wanted host params if input param is a table. The single parameter if input param is a string 
function ScBroker:get_host_infos(host_id, info)
  -- return because host_id isn't valid
  if host_id == nil or host_id == "" then
    self.sc_logger:warning("[sc_broker:get_host_infos]: host id is nil")
    return false
  end
  
  -- prepare return table with host information
  local host = {
    host_id = host_id
  }

  -- return host_id only if no specific param is asked
  if info == nil then
    return host
  end

  -- get host information from broker cache
  local host_info = broker_cache:get_host(host_id)

  -- return host_id only if no host information were found in broker cache
  if not host_info then
    self.sc_logger:warning("[sc_broker:get_host_infos]: No host information found for host_id:  " .. tostring(host_id) .. ". Restarting centengine should fix this.")  
    self.sc_trigger:run_trigger("sc_broker:get_host_infos", "on-cache-miss", { host_id = host_id })
    return host
  end

  -- get the desired param and return the information
  if type(info) == "string" then
    if host_info[info] then
      return host_info[info]
    end
  end

  -- get all the desired params and return the information
  if type(info) == "table" then
    for _, param in ipairs(info) do
      if host_info[param] then
        host[param] = host_info[param]
      end
    end

    return host
  end
end

--- get_service_infos: retrieve the the desired service informations
-- @param host_id (number)
-- @param service_id (number)
-- @param info (string|table) the name of the wanted service parameter or a table of all wanted service parameters
-- @return false (boolean) if host_id and/or service_id are nil or empty 
-- @return service (any) a table of all wanted service params if input param is a table. A single parameter if input param is a string 
function ScBroker:get_service_infos(host_id, service_id, info)
  -- return because host_id or service_id isn't valid
  if host_id == nil or host_id == "" or service_id == nil or service_id == "" then
    self.sc_logger:warning("[sc_broker:get_service_infos]: host id or service id is invalid")
    return false
  end
  
  -- prepare return table with service information
  local service = {
    host_id = host_id,
    service_id = service_id
  }

  -- return host_id and service_id only if no specific param is asked
  if info == nil then
    return service
  end

  -- get service information from broker cache
  local service_info = broker_cache:get_service(host_id, service_id)

  -- return host_id and service_id only if no host information were found in broker cache
  if not service_info then
    self.sc_logger:warning("[sc_broker:get_service_infos]: No service information found for host_id:  " .. tostring(host_id) .. " and service_id: " .. tostring(service_id) 
      .. ". Restarting centengine should fix this.")  
    self.sc_trigger:run_trigger("sc_broker:get_service_infos", "on-cache-miss", { host_id = host_id, service_id = service_id })
    return service
  end

  -- get the desired param and return the information
  if type(info) == "string" then
    if service_info[info] then
      return service_info[info]
    end
  end

  -- get all the desired params and return the information
  if type(info) == "table" then
    for _, param in ipairs(info) do
      if service_info[param] then
        service[param] = service_info[param]
      end
    end

    return service
  end
end

--- get_hostgroups: retrieve hostgroups from host_id
-- @param host_id (number)
-- @return false (boolean) if host id is invalid or no hostgroup found
-- @return hostgroups (table) a table of all hostgroups for the host 
function ScBroker:get_hostgroups(host_id)
  -- return false if host id is invalid
  if host_id == nil or host_id == "" then 
    self.sc_logger:warning("[sc_broker:get_hostgroup]: host id is nil or empty")
    return false
  end

  -- get hostgroups
  local hostgroups = broker_cache:get_hostgroups(host_id)

  -- return false if no hostgroups were found
  if not hostgroups and self.params.enable_broker_cache_db_fallback ~= 1 then
    self.sc_trigger:run_trigger("sc_broker:get_hostgroups", "on-cache-miss", { host_id = host_id })
    return false
  elseif not hostgroups and self.params.enable_broker_cache_db_fallback == 1 then
    self.sc_logger:debug("[sc_broker:get_hostgroups]: No hostgroups found for host_id: " .. tostring(host_id)
      .. ". enable_broker_cache_db_fallback is enabled, trying to get information from the database...")
    local escaped_host_id = self.sc_database:escape(tonumber(host_id))

    if not escaped_host_id then
      self.sc_logger:error("[sc_broker:get_hostgroups]: couldn't escape host_id: " .. tostring(host_id) .. ". Can't search hostgroups in the database")
      return false
    end

    -- need to make sure that we have the exact same index names than what is returned by broker cache
    local query = [[
      SELECT hg.hostgroup_id AS group_id,
        hg.name AS group_name
      FROM hosts_hostgroups hhg
      INNER JOIN hostgroups hg ON hg.hostgroup_id = hhg.hostgroup_id
      WHERE hhg.host_id = ]] .. escaped_host_id

    local result = self.sc_database:execute(query)
    self.sc_trigger:run_trigger("sc_broker:get_hostgroups", "on-db-fallback", { host_id = host_id, sc_database = self.sc_database, query = query, result = result })

    if not result then
      self.sc_logger:error("[sc_broker:get_hostgroups]: couldn't get hostgroups for host_id: " .. escaped_host_id .. " from the database")
      return false
    end

    if not result[1] then
      return false
    end

    -- broker cache returns group_id as a number while the database returns it as a string
    for _, group in ipairs(result) do
      group.group_id = tonumber(group.group_id)
    end

    hostgroups = result
  end

  return hostgroups
end

--- get_servicegroups: retrieve servicegroups from service_id
-- @param host_id (number)
-- @param service_id (number)
-- @return false (boolean) if host_id or service_id are invalid or no service group found
-- @return servicegroups (table) a table of all servicegroups for the service
function ScBroker:get_servicegroups(host_id, service_id)
  -- return false if service id is invalid
  if host_id == nil or host_id == "" or service_id == nil or service_id == "" then 
    self.sc_logger:warning("[sc_broker:get_servicegroups]: service id is nil or empty")
    return false
  end

  -- get servicegroups
  local servicegroups = broker_cache:get_servicegroups(host_id, service_id)

  -- return false if no servicegroups were found
  if not servicegroups and self.params.enable_broker_cache_db_fallback ~= 1 then
    self.sc_trigger:run_trigger("sc_broker:get_servicegroups", "on-cache-miss", { host_id = host_id, service_id = service_id })
    return false
  elseif not servicegroups and self.params.enable_broker_cache_db_fallback == 1 then
    self.sc_logger:debug("[sc_broker:get_servicegroups]: No servicegroups found for host_id: " .. tostring(host_id)
      .. " and service_id: " .. tostring(service_id) .. ". enable_broker_cache_db_fallback is enabled, trying to get information from the database...")
    local escaped_host_id = self.sc_database:escape(tonumber(host_id))
    local escaped_service_id = self.sc_database:escape(tonumber(service_id))

    if not escaped_host_id or not escaped_service_id then
      self.sc_logger:error("[sc_broker:get_servicegroups]: couldn't escape host_id: " .. tostring(host_id) .. " or service_id: " .. tostring(service_id)
        .. ". Can't search servicegroups in the database")
      return false
    end

    -- need to make sure that we have the exact same index names than what is returned by broker cache
    local query = [[
      SELECT sg.servicegroup_id AS group_id,
        sg.name AS group_name
      FROM services_servicegroups ssg
      INNER JOIN servicegroups sg ON sg.servicegroup_id = ssg.servicegroup_id
      WHERE ssg.host_id = ]] .. escaped_host_id .. " AND ssg.service_id = " .. escaped_service_id

    local result = self.sc_database:execute(query)
    self.sc_trigger:run_trigger("sc_broker:get_servicegroups", "on-db-fallback", { host_id = host_id, service_id = service_id, sc_database = self.sc_database, query = query, result = result })

    if not result then
      self.sc_logger:error("[sc_broker:get_servicegroups]: couldn't get servicegroups for host_id: " .. escaped_host_id
        .. " and service_id: " .. escaped_service_id .. " from the database")
      return false
    end

    if not result[1] then
      return false
    end

    -- broker cache returns group_id as a number while the database returns it as a string
    for _, group in ipairs(result) do
      group.group_id = tonumber(group.group_id)
    end

    servicegroups = result
  end

  return servicegroups
end

--- get_severity: retrieve severity from host or service
-- @param host_id (number)
-- @param [opt] service_id (number)
-- @return false (boolean) if host id is invalid or no severity were found
-- @return severity (table) all the severity from the host or the service 
function ScBroker:get_severity(host_id, service_id)
  -- return false if host id is invalid
  if host_id == nil or host_id == "" then 
    self.sc_logger:warning("[sc_broker:get_severity]: host id is nil or empty")
    return false
  end

  local service_id = service_id or nil
  local severity = nil
  local object_info = nil

  if service_id == nil then
    -- get host severity
    severity = broker_cache:get_severity(host_id)
    object_info = "host id: " .. tostring(host_id)
  else
    -- get service severity
    severity = broker_cache:get_severity(host_id, service_id)
    object_info = "host id: " .. tostring(host_id) .. " and service id: " .. tostring(service_id)
  end

  if severity then
    return severity
  end

  -- return false if no severity were found and db fallback is disabled
  if self.params.enable_broker_cache_db_fallback ~= 1 then
    self.sc_logger:warning("[sc_broker:get_severity]: no severity found in broker cache for " .. object_info)
    self.sc_trigger:run_trigger("sc_broker:get_severity", "on-cache-miss", { host_id = host_id, service_id = service_id })
    return false
  end

  self.sc_logger:debug("[sc_broker:get_severity]: no severity found in broker cache for " .. object_info
    .. ". enable_broker_cache_db_fallback is enabled, trying to get information from the database...")
  local escaped_host_id = self.sc_database:escape(tonumber(host_id))

  if not escaped_host_id then
    self.sc_logger:error("[sc_broker:get_severity]: couldn't escape host_id: " .. tostring(host_id) .. ". Can't search severity in the database")
    return false
  end

  -- in the resources table, a host is type 1 with id = host_id. A service is type 0 with id = service_id and parent_id = host_id
  local resource_filter = "r.type = 1 AND r.id = " .. escaped_host_id

  if service_id ~= nil then
    local escaped_service_id = self.sc_database:escape(tonumber(service_id))

    if not escaped_service_id then
      self.sc_logger:error("[sc_broker:get_severity]: couldn't escape service_id: " .. tostring(service_id) .. ". Can't search severity in the database")
      return false
    end

    resource_filter = "r.type = 0 AND r.id = " .. escaped_service_id .. " AND r.parent_id = " .. escaped_host_id
  end

  local query = [[
    SELECT s.level
    FROM resources r
    INNER JOIN severities s ON s.severity_id = r.severity_id
    WHERE ]] .. resource_filter .. " LIMIT 1"

  local result = self.sc_database:execute(query)
  self.sc_trigger:run_trigger("sc_broker:get_severity", "on-db-fallback", { host_id = host_id, service_id = service_id, sc_database = self.sc_database, query = query, result = result })

  if not result then
    self.sc_logger:error("[sc_broker:get_severity]: couldn't get severity for " .. object_info .. " from the database")
    return false
  end

  -- broker cache returns the severity level as a number while the database returns it as a string
  severity = result[1] and tonumber(result[1].level)

  if not severity then
    self.sc_logger:warning("[sc_broker:get_severity]: no severity found for " .. object_info .. " in the broker cache nor in the database.")
    return false
  end

  return severity
end

--- get_instance: retrieve poller from instance_id
-- @param host_id (number)
-- @return false (boolean) if host_id is invalid or no instance found in cache
-- @return name (string) the name of the instance
function ScBroker:get_instance(instance_id)
  -- return false if instance_id is invalid
  if instance_id == nil or instance_id == "" then
    self.sc_logger:warning("[sc_broker:get_instance]: instance id is nil or empty")
    return false
  end

  -- get instance name
  local name = broker_cache:get_instance_name(instance_id)

  -- return false if no instance name is found
  if not name and self.params.enable_broker_cache_db_fallback ~= 1 then
    self.sc_logger:warning("[sc_broker:get_instance]: couldn't get instance name from broker cache for instance id: " .. tostring(instance_id))
    self.sc_trigger:run_trigger("sc_broker:get_instance", "on-cache-miss", { instance_id = instance_id })
    return false
  elseif not name and self.params.enable_broker_cache_db_fallback == 1 then
    self.sc_logger:debug("[sc_broker:get_instance]: couldn't get instance name from broker cache for instance id: " .. tostring(instance_id)
      .. ". enable_broker_cache_db_fallback is enabled, trying to get information from the database...")
    local escaped_instance_id = self.sc_database:escape(tonumber(instance_id))

    if not escaped_instance_id then
      self.sc_logger:error("[sc_broker:get_instance]: couldn't escape instance_id: " .. tostring(instance_id) .. ". Can't search instance name in the database")
      return false
    end

    local query = "SELECT name FROM instances WHERE instance_id = " .. escaped_instance_id .. " LIMIT 1"
    local result = self.sc_database:execute(query)
    self.sc_trigger:run_trigger("sc_broker:get_instance", "on-db-fallback", { instance_id = instance_id, sc_database = self.sc_database, query = query, result = result })

    if not result then
      self.sc_logger:error("[sc_broker:get_instance]: couldn't get instance name for instance_id: " .. escaped_instance_id .. " from the database")
      return false
    end

    name = result[1] and result[1].name

    if not name then
      self.sc_logger:warning("[sc_broker:get_instance]: couldn't get instance name for instance id: " .. tostring(instance_id)
        .. " in the broker cache nor in the database.")
      return false
    end
  end

  return name
end

--- get_ba_info: retrieve ba name and description from ba id
-- @param ba_id (number)
-- @return false (boolean) if the ba_id is invalid or no information were found in the broker cache
-- @return ba_info (table) a table with the name and description of the ba
function ScBroker:get_ba_infos(ba_id)
  -- return false if ba_id is invalid
  if ba_id == nil or ba_id == "" then 
    self.sc_logger:warning("[sc_broker:get_ba_infos]: ba id is nil or empty")
    return false
  end

  -- get ba info
  local ba_info = broker_cache:get_ba(ba_id)

  -- return false if no informations are found
  if ba_info == nil and self.params.enable_broker_cache_db_fallback ~= 1 then
    self.sc_logger:warning("[sc_broker:get_ba_infos]: couldn't get ba informations in cache for ba_id: " .. tostring(ba_id))
    self.sc_trigger:run_trigger("sc_broker:get_ba_infos", "on-cache-miss", { ba_id = ba_id })
    return false
  elseif ba_info == nil and self.params.enable_broker_cache_db_fallback == 1 then
    self.sc_logger:debug("[sc_broker:get_ba_infos]: couldn't get ba informations in cache for ba_id: " .. tostring(ba_id)
      .. ". enable_broker_cache_db_fallback is enabled, trying to get information from the database...")
    local escaped_ba_id = self.sc_database:escape(tonumber(ba_id))

    if not escaped_ba_id then
      self.sc_logger:error("[sc_broker:get_ba_infos]: couldn't escape ba_id: " .. tostring(ba_id) .. ". Can't search ba informations in the database")
      return false
    end

    -- column names are the same as the index names returned by the broker cache
    local query = "SELECT ba_id, ba_name, ba_description FROM mod_bam_reporting_ba WHERE ba_id = " .. escaped_ba_id .. " LIMIT 1"
    local result = self.sc_database:execute(query)
    self.sc_trigger:run_trigger("sc_broker:get_ba_infos", "on-db-fallback", { ba_id = ba_id, sc_database = self.sc_database, query = query, result = result })

    if not result then
      self.sc_logger:error("[sc_broker:get_ba_infos]: couldn't get ba informations for ba_id: " .. escaped_ba_id .. " from the database")
      return false
    end

    ba_info = result[1]

    if not ba_info then
      self.sc_logger:warning("[sc_broker:get_ba_infos]: couldn't get ba informations for ba_id: " .. tostring(ba_id)
        .. " in the broker cache nor in the database.")
      return false
    end

    -- broker cache returns ba_id as a number while the database returns it as a string
    ba_info.ba_id = tonumber(ba_info.ba_id)
  end

  return ba_info
end

--- get_bvs_infos: retrieve bv name and description from ba_id
-- @param ba_id (number) 
-- @param false (boolean) if ba_id is invalid or no information are found in the broker_cache
-- @return bvs (table) name and description of all the bvs 
function ScBroker:get_bvs_infos(ba_id)
  -- return false if ba_id is invalid
  if ba_id == nil or ba_id == "" then 
    self.sc_logger:warning("[sc_broker:get_bvs]: ba id is nil or empty")
    return false
  end

  -- get bvs id
  local bvs_id = broker_cache:get_bvs(ba_id)
  local found_bv = false
  local bvs = {}

  if bvs_id == nil or bvs_id == "" then
    self.sc_logger:warning("[sc_broker:get_bvs]: couldn't get bvs for ba id: " .. tostring(ba_id))
  else
    local bv_infos = nil

    -- get bv info (name + description) for each found bv
    for _, id in ipairs(bvs_id) do
      bv_infos = broker_cache:get_bv(id)

      -- add bv information to the list
      if bv_infos then
        table.insert(bvs, bv_infos)
        found_bv = true
      else
        self.sc_logger:warning("[sc_broker:get_bvs]: couldn't get bv information for bv id: " .. tostring(id))
      end
    end
  end

  if found_bv then
    return bvs
  end

  -- return false if there are no bv information in the broker cache and db fallback is disabled
  if self.params.enable_broker_cache_db_fallback ~= 1 then
    self.sc_trigger:run_trigger("sc_broker:get_bvs_infos", "on-cache-miss", { ba_id = ba_id })
    return false
  end

  self.sc_logger:debug("[sc_broker:get_bvs]: couldn't get bvs information in cache for ba_id: " .. tostring(ba_id)
    .. ". enable_broker_cache_db_fallback is enabled, trying to get information from the database...")
  local escaped_ba_id = self.sc_database:escape(tonumber(ba_id))

  if not escaped_ba_id then
    self.sc_logger:error("[sc_broker:get_bvs]: couldn't escape ba_id: " .. tostring(ba_id) .. ". Can't search bvs information in the database")
    return false
  end

  local query = [[
    SELECT bv.bv_id,
      bv.bv_name,
      bv.bv_description
    FROM mod_bam_reporting_relations_ba_bv rel
    INNER JOIN mod_bam_reporting_bv bv ON bv.bv_id = rel.bv_id
    WHERE rel.ba_id = ]] .. escaped_ba_id

  local result = self.sc_database:execute(query)
  self.sc_trigger:run_trigger("sc_broker:get_bvs_infos", "on-db-fallback", { ba_id = ba_id, sc_database = self.sc_database, query = query, result = result })

  if not result then
    self.sc_logger:error("[sc_broker:get_bvs]: couldn't get bvs information for ba_id: " .. escaped_ba_id .. " from the database")
    return false
  end

  if not result[1] then
    self.sc_logger:warning("[sc_broker:get_bvs]: couldn't get bvs information for ba_id: " .. tostring(ba_id)
      .. " in the broker cache nor in the database.")
    return false
  end

  -- broker cache returns bv_id as a number while the database returns it as a string
  for _, bv in ipairs(result) do
    bv.bv_id = tonumber(bv.bv_id)
  end

  return result
end

return sc_broker
