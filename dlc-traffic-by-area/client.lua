local spawnedVehicles = {}
local nodeFlags = 0
local zMeasureMult = 1.0
local zTolerance = 0.0

local function getZoneCars(zoneName)
  if not zoneName or zoneName == "" then return Config.DefaultZoneCars end
  local list = Config.ZoneCars and Config.ZoneCars[zoneName]
  if list and #list > 0 then return list end
  return Config.DefaultZoneCars
end

-- Returns true if spawn at (sx,sy,sz) is behind or to the side of the player (not in front).
local function isSpawnNotInFront(px, py, sx, sy, ped)
  if not Config.AvoidSpawnInFront then return true end
  local h = GetEntityHeading(ped) * (math.pi / 180.0)
  local fwdX = -math.sin(h)
  local fwdY = math.cos(h)
  local dx = sx - px
  local dy = sy - py
  local len = math.sqrt(dx * dx + dy * dy)
  if len < 1.0 then return false end
  local dot = (dx * fwdX + dy * fwdY) / len
  return dot <= 0.25
end

-- Returns true if no vehicle is within radius of (sx, sy, sz).
local function isSpawnClear(sx, sy, sz)
  local r = (type(Config.MinClearRadius) == "number" and Config.MinClearRadius > 0) and Config.MinClearRadius or 12.0
  local closest = GetClosestVehicle(sx, sy, sz, r, 0, 0)
  return not closest or closest == 0 or not DoesEntityExist(closest)
end

local function getRandomSpawnCoords()
  local ped = PlayerPedId()
  local coords = GetEntityCoords(ped)
  local minDist = Config.MinSpawnDistance or 55.0
  local maxDist = Config.MaxSpawnDistance or 95.0
  if maxDist <= minDist then maxDist = minDist + 40.0 end

  for _ = 1, 12 do
    local angle = math.random() * 2.0 * math.pi
    if Config.AvoidSpawnInFront then
      local h = GetEntityHeading(ped) * (math.pi / 180.0)
      angle = h + math.pi + (math.random() - 0.5) * 1.8 * math.pi
    end
    local dist = minDist + (math.random() * (maxDist - minDist))
    local x = coords.x + math.cos(angle) * dist
    local y = coords.y + math.sin(angle) * dist
    local z = coords.z + 5.0
    local found, pos, heading = GetClosestVehicleNodeWithHeading(x, y, z, nodeFlags, zMeasureMult, zTolerance)
    if not found or not pos then
      found, pos, heading = GetNthClosestVehicleNodeWithHeading(x, y, z, math.random(0, 4), nodeFlags, zMeasureMult, zTolerance)
    end
    local sx, sy, sz = pos and pos.x, pos and pos.y, pos and (pos.z or coords.z)
    if not sx or not sy then
      local ok, gz = GetGroundZFor_3dCoord(x, y, z, false)
      sx, sy, sz = x, y, (ok and gz and gz > 0.0) and gz or coords.z
    end
    if not isSpawnNotInFront(coords.x, coords.y, sx, sy, ped) then goto next_attempt end
    if not isSpawnClear(sx, sy, sz) then goto next_attempt end
    return sx, sy, sz, heading or 0.0
    ::next_attempt::
  end
  return nil, nil, nil, nil
end

local function cleanupFarVehicles()
  local ped = PlayerPedId()
  local coords = GetEntityCoords(ped)
  local i = 1
  while i <= #spawnedVehicles do
    local v = spawnedVehicles[i]
    if not DoesEntityExist(v) then
      table.remove(spawnedVehicles, i)
    else
      local d = #(GetEntityCoords(v) - coords)
      if d > Config.DespawnDistance then
        SetEntityAsMissionEntity(v, true, true)
        DeleteEntity(v)
        table.remove(spawnedVehicles, i)
      else
        i = i + 1
      end
    end
  end
end

local function spawnOneDlcTraffic()
  if not Config.Enabled then return end
  cleanupFarVehicles()
  if #spawnedVehicles >= Config.MaxSpawned then return end

  local ped = PlayerPedId()
  local coords = GetEntityCoords(ped)
  local zoneName = GetNameOfZone(coords.x, coords.y, coords.z)
  local cars = getZoneCars(zoneName)
  if not cars or #cars == 0 then return end

  local modelName = cars[math.random(1, #cars)]
  local modelHash = type(modelName) == "string" and GetHashKey(modelName) or modelName
  if not modelHash or modelHash == 0 then return end

  RequestModel(modelHash)
  local timeout = 0
  while not HasModelLoaded(modelHash) and timeout < 100 do
    Wait(10)
    timeout = timeout + 1
  end
  if not HasModelLoaded(modelHash) then return end

  local sx, sy, sz, heading = getRandomSpawnCoords()
  if not sx then SetModelAsNoLongerNeeded(modelHash) return end

  local vehicle = CreateVehicle(modelHash, sx, sy, sz, heading, false, false)
  if not vehicle or not DoesEntityExist(vehicle) then SetModelAsNoLongerNeeded(modelHash) return end

  SetEntityAsMissionEntity(vehicle, true, true)
  SetVehicleOnGroundProperly(vehicle)
  SetVehicleEngineOn(vehicle, true, true, false)
  SetVehicleNeedsToBeHotwired(vehicle, false)

  local pedModel = GetHashKey("a_m_m_business_01")
  RequestModel(pedModel)
  timeout = 0
  while not HasModelLoaded(pedModel) and timeout < 50 do
    Wait(10)
    timeout = timeout + 1
  end
  if not HasModelLoaded(pedModel) then
    SetModelAsNoLongerNeeded(modelHash)
    DeleteEntity(vehicle)
    return
  end

  local driver = CreatePedInsideVehicle(vehicle, 26, pedModel, -1, true, false)
  SetModelAsNoLongerNeeded(pedModel)
  SetModelAsNoLongerNeeded(modelHash)

  if not driver or not DoesEntityExist(driver) then
    DeleteEntity(vehicle)
    return
  end

  SetBlockingOfNonTemporaryEvents(driver, true)
  TaskVehicleDriveWander(driver, vehicle, 18.0, 786603)
  table.insert(spawnedVehicles, vehicle)
end

CreateThread(function()
  while true do
    if Config and Config.Enabled and Config.SpawnIntervalMs and Config.SpawnIntervalMs > 0 then
      spawnOneDlcTraffic()
    end
    Wait(Config and Config.SpawnIntervalMs or 18000)
  end
end)

CreateThread(function()
  while true do
    Wait(8000)
    cleanupFarVehicles()
  end
end)

AddEventHandler("onResourceStop", function(name)
  if GetCurrentResourceName() ~= name then return end
  for _, v in ipairs(spawnedVehicles) do
    if DoesEntityExist(v) then
      SetEntityAsMissionEntity(v, true, true)
      DeleteEntity(v)
    end
  end
  spawnedVehicles = {}
end)
