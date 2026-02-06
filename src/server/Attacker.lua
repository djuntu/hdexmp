-- Handles an attacker class which will attempt to attack
-- the nearest player with a series of techniques.
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local Server = game:GetService("ServerScriptService")

-- Dependencies
local Promise = require(Server.Packages.promise)
local Sequent = require(Server.Packages.sequent)
local Silo = require(Server.Packages.silo)
local BufferUtil = require(Server.Packages["buffer-util"])
local Timer = require(Server.Packages.timer)
local Trove = require(Server.Packages.trove)

-- Variables & Configuration
local EXPECTED_FOR_ERROR = "Expected %s for %s got other or null."
local INVALID_ENUM_ERROR = "Enum %s does not belong to %s."

-- Private functions
local function elementExistsInDictionary(dict, element: any)
	for _, e in pairs(dict) do
		if element == e then
			return true
		end
	end

	return false
end

-- Class
local Attacker = {
	-- Provide a prototype to allow derivation from the base attacker.
	prototype = {},
	verbose = true,
}
Attacker.__index = Attacker.prototype

function Attacker.new(config: AttackerConfig)
	-- Ensure config is correct and can be utilized.
	assert(config and typeof(config) == "table", string.format(EXPECTED_FOR_ERROR, "table", "AttackerConfig"))
	assert(config.name and typeof(config.name) == "string", string.format(EXPECTED_FOR_ERROR, "string", "config.name"))
	assert(
		config.entityState and typeof(config.entityState) == "table",
		string.format(EXPECTED_FOR_ERROR, "State", "config.entityState")
	)

	-- Create `Attacker`:
	local self = setmetatable({}, Attacker)

	self.name = config.name
	self.currentPosition = config.spawnLocation or Vector3.one

	self.maxTargetDistance = config.maxTargetDistance or 50
	self.desiredTargetsAmount = config.desiredTargetsAmount or 4
	self.breathRate = config.breathRate or 1
	self.attackableDistance = config.attackableDistance or 5
	self.humanoid = config.humanoid or nil
	self.speed = config.speed or 5

	-- Create the predicate for deciding whether a player can be a target or not:
	self.isInDistance = function(player: Player)
		local character = player.Character
		if not character then
			return false
		end

		local humanoidRootPart: BasePart = character:FindFirstChild("HumanoidRootPart")
		if not humanoidRootPart then
			return false
		end

		return (self.currentPosition - humanoidRootPart.Position).Magnitude <= self.maxTargetDistance
	end

	if config.canBeTargetted then
		self.canBeTargetted = function(player: Player)
			return self.isInDistance(player) and config.canBeTargetted(player)
		end
	else
		self.canBeTargetted = self.isInDistance
	end

	self.Tasks = {
		["Passive"] = 1,
		["Attacking"] = 2,
		["Dead"] = 3,
		["Neutral"] = 4, -- Default
	}

	self.Events = {
		StartAttacking = Sequent.new(true),
		StopAttacking = Sequent.new(true),
	}

	self.EventsTrove = Trove.new()
	self.ThrottleTrove = Trove.new()

	-- Instantiate the runtime properties for inferred typing
	-- and to limit the need for excessive type validation.
	self._targetsBuffer = self:CreateTargets()
	self._lifeCycle = nil
	self._hooks = {}
	self._disconnectHookSubscriber = nil
	self._movementCallback = nil

	-- Combine the normal Attacker's state with the provided
	-- one. This means users can fully customize the attacker
	-- whilst allowing prototypical methods to be shared across
	-- all Attackers.
	local baseState = Silo.new({
		Health = 100,
		Task = self.Tasks.Neutral,
		CurrentTarget = nil,
		IsMoving = false,
	}, {
		HealHP = function(state, hp: number)
			state.Health += hp
		end,
		DamageHP = function(state, hp: number)
			state.Health -= hp
		end,
		SetTask = function(state, task)
			if elementExistsInDictionary(self.Tasks, task) then
				state.Task = task
				return
			end

			warn(string.format(INVALID_ENUM_ERROR, `{task}`, "AttackerTasks"))
		end,
		SetTarget = function(state, target: Player)
			state.CurrentTarget = target
		end,
		SetIsMoving = function(state, isMoving: boolean)
			state.IsMoving = isMoving
		end,
	})
	self.state = Silo.combine({ baseState, config.entityState })

	-- Utilize the configuration that we've managed to then set up our attacker.
	local success = Promise.all({
		self:GetTargets(),
		self:SubscribeStateForHooks(),
	}):await()

	if success then
		self:_Log(`Successfully set up Attacker {self.name}`, "SET_UP")

		self:AddHook("StateChanged_CurrentTarget", function(new, old)
			self:_Log(`Targetting {new} - previous: {old}`, "STATE_CHANGED")
			self:TryAttack(new)
		end)

		self:AddHook("StateChanged_Task", function(new, old)
			self:_Log(`Now tasking {new} - previous: {old}`, "STATE_CHANGED")

			if old == self.Tasks.Attacking then
				self.Events.StopAttacking:Fire()
			end
		end)
		self:StartLifecycle()
	end

	return self
end

-- Utility methods:
function Attacker.prototype:_Log(message: string, prefix: string?)
	if Attacker.verbose then
		print(`[{prefix or "LOG"}] {message}`)
	end
end

-- Overrideable methods:
function Attacker.prototype:StartAttacking()
	local state = self.state:GetState()[1]
	local isEntity = self:IsEntity()

	if state.IsMoving then
		return
	end

	-- Clean up any old troves and reset state:
	self.ThrottleTrove:Destroy()

	-- Move toward the target:
	local target = state.CurrentTarget
	if not target then
		return
	end

	self.state:Dispatch(self.state.Actions.SetIsMoving(true))
	self.ThrottleTrove:Add(RunService.Stepped:Connect(function(elapsed, deltaTime: number)
		if not target.Character then
			return
		end

		if not target.Character.HumanoidRootPart then
			return
		end


		local position: Vector3 = self.currentPosition
		local targetPosition: Vector3 = target.Character.HumanoidRootPart.Position
		self.currentPosition = position:Lerp(targetPosition, deltaTime * self.speed)

		if isEntity then
			if not self.humanoid.PrimaryPart then
				return
			end

			self.humanoid.PrimaryPart.Position = self.currentPosition
		end
	end))
end

function Attacker.prototype:CanAttack(): boolean
	local state = self.state:GetState()[1]
	local currentTarget = state.CurrentTarget

	return self.canBeTargetted(currentTarget)
		and (self.currentPosition - currentTarget.Character.HumanoidRootPart.Position).Magnitude
			< self.attackableDistance
end

-- Abstract methods:
function Attacker.prototype:Attack(target: Player)
	print(`Attacker {self.name} #Attack is an abstract method and needs to be implemented post instantiation.`)
end

-- Public methods:
-- Begins the "lifecycle" of the attacker- this is the
-- regular updates whilst the attacker is alive.
function Attacker.prototype:StartLifecycle()
	if self._lifeCycle then
		warn(`Attacker {self.name} is already alive.`)
		return
	end

	self._lifeCycle = Timer.new(self.breathRate)
	self._lifeCycle.Tick:Connect(function()
		self:AttackTargetIfPossible()
	end)

	self._lifeCycle:StartNow()
	self.state:Dispatch(self.state.Actions.SetTask(self.Tasks.Passive))
end

-- Kills the "lifecycle" of the attacker- puts the attacker
-- in a dead state and the attacker doesn't do anything.
function Attacker.prototype:EndLifecycle(disconnectEvents: boolean?)
	if not self._lifeCycle or self._lifeCycle and not Timer.is(self._lifeCycle) then
		warn(`Attempted to end Attacker {self.name}'s lifecycle despite it not having a lifecycle.`)
	end

	self._lifeCycle:Destroy()
	self.state:Dispatch(self.state.Actions.SetTask(self.Tasks.Dead))

	-- If we want to give the Attacker completely different behavior
	-- when they "respawn", then we can disconnect all our events
	-- on death.
	if disconnectEvents then
		self.EventsTrove:Destroy()
	end
end

-- Tries to attack the given target or stops attacking if said
-- target is nil.
function Attacker.prototype:TryAttack(target: Player?)
	if target == nil then
		self.Events.StopAttacking:Fire(target)
	else
		self.Events.StartAttacking:Fire(target)
	end
end
-- Attacks a target if the Attacker is alive and is currently
-- capable of attacking.
function Attacker.prototype:AttackTargetIfPossible()
	local state = self.state:GetState()[1]
	local currentTask = state.Task

	if currentTask ~= self.Tasks.Passive then
		if currentTask ~= self.Tasks.Attacking then
			-- Attacker cannot attack right now.
			self:_Log(`Attacker {self.name} can not attack right now.`, "BREATH")
			return
		end

		-- We are attacking- but should we still attack this target?
		local currentTarget = state.CurrentTarget

		if currentTarget and self.canBeTargetted(currentTarget) then
			-- We can continue our attack cycle!
			self:_Log(`Attacker {self.name} is already attacking a target!`, "BREATH")
			self:TryAttack(currentTarget)
			return
		end
	end

	-- We've determined that we need to search for a new target:
	self:_Log(`Attacker {self.name} is attempting to search for new target...`, "BREATH")
	self:GetTargets()
		:andThen(function()
			local foundTarget: boolean, target: Player? = self:FindTarget()

			if foundTarget then
				-- Dispatch a new target to the state:
				self.state:Dispatch(self.state.Actions.SetTask(self.Tasks.Attacking))
				self.state:Dispatch(self.state.Actions.SetTarget(target))
			else
				print("no targets...")
				self.state:Dispatch(self.state.Actions.SetTask(self.Tasks.Passive))
				self.state:Dispatch(self.state.Actions.SetTarget(nil))
			end
		end)
		:catch(function(e: string)
			warn(`Attacker {self.name} is struggling to get any targets.\n{e}`)
		end)
end

-- Get all the possible targets and write them to a buffer,
-- then shrink said buffer if we have not found enough targets.
function Attacker.prototype:GetTargets()
	return Promise.new(function(resolve)
		self._targetsBuffer = self:CreateTargets()

		local targetsFound = 0
		local maxTargets = self.desiredTargetsAmount

		for _, player: Player in Players:GetPlayers() do
			if self.canBeTargetted(player) then
				self._targetsBuffer:WriteString(player.Name)
				targetsFound += 1
			end

			if targetsFound == maxTargets then
				break
			end
		end

		self._targetsBuffer:Shrink()
		resolve()
	end)
end

-- Determines whether the Attacker is an actual moving entity.
function Attacker.prototype:IsEntity()
	return self.humanoid and true or false
end

-- Create a BufferWriter for the desired targets.
function Attacker.prototype:CreateTargets()
	return BufferUtil.writer(buffer.create(self.desiredTargetsAmount))
end

-- Finds a target from the targets buffer.
function Attacker.prototype:FindTarget()
	-- We use the size of the buffer as we do not need to try any more times
	-- than the amount of options given.
	local bufferWriter = self._targetsBuffer
	if not bufferWriter then
		warn("No targets are available.")
		return
	end

	local bufferReader = BufferUtil.reader(bufferWriter:ToString())

	-- This promise is the main search method for the Attacker.
	local findBestTarget = function()
		return Promise.new(function(resolve, reject)
			local target: string = bufferReader:ReadString()

			-- Check the player still is in game:
			if not Players:FindFirstChild(target) then
				reject()
			end

			-- Check that they can be targetted:
			local playerTarget = Players:FindFirstChild(target)
			if not playerTarget.Character then
				reject()
			end

			local humanoid: Humanoid = playerTarget.Character:FindFirstChild("Humanoid")
			if not humanoid then
				reject()
			end

			local isDead = humanoid.Health < 1
			if isDead then
				reject()
			end

			-- Check the predicate provided by the Attacker:
			local canBeTargetted = self.canBeTargetted(playerTarget)
			if not canBeTargetted then
				reject()
			end

			-- We can target this player!
			resolve(playerTarget)
		end)
	end

	-- As this can fail we want to retry for all the targets to
	-- allow for a "second option", "third option" etc instead of giving up
	-- after one failure...
	local targetSize = bufferReader:GetSize()
	local maxRetries = self.desiredTargetsAmount

	if targetSize == 0 then
		return nil
	end

	-- The size of the buffer equates to the number of targets- so in its
	-- current state it is misleading the logic- so we check if there's only
	-- one possible target and if not, we subtract 1 from the retries (as the
	-- first attempt is not counted), and then try again.
	local found, target: Player? = Promise.retry(findBestTarget, maxRetries):await()

	return found, target
end

-- Ensure hooks are linked to their states. As state is customizable,
-- we use a subscriber and then call any hooks from there instead of
-- watching individual set states.
function Attacker.prototype:SubscribeStateForHooks()
	return Promise.new(function(resolve, reject)
		local function stateIsDifferent(state, newState, oldState)
			return newState[state] ~= oldState[state]
		end

		if self._disconnectHookSubscriber then
			reject()
		end

		local unsubscribe = self.state:Subscribe(function(newState, oldState)
			newState = newState[1]
			oldState = oldState[1]
			for state, value in pairs(newState) do
				-- Check if there is a hook first before making
				-- a comparison:
				local hookName = "StateChanged_" .. state
				if not self:GetHook(hookName) then
					continue
				end

				if stateIsDifferent(state, newState, oldState) then
					self:GetHook(hookName)(value, oldState[state])
				end
			end
		end)

		self._disconnectHookSubscriber = unsubscribe
		resolve()
	end)
end

-- Use Sequent to allow for fallback/failsafe actions being taken
-- when an Attacker event occurs.
function Attacker.prototype:Listen(attackerEvent: string, fallback: (...any) -> (), priority: number?)
	if not self.Events[attackerEvent] then
		warn(`Attacker {self.name} has no AttackerEvent called {attackerEvent}`)
		return
	end

	local connectable = self.Events[attackerEvent]
	self.EventsTrove:Add(connectable:Connect(fallback, priority or Sequent.Priority.Normal))
end

-- Allow for hook configuration to be used in code:
function Attacker.prototype:AddHook(name: string, callbackFn: (...any) -> any?)
	self._hooks[name] = callbackFn
end

function Attacker.prototype:GetHook(name: string)
	return self._hooks[name]
end

-- Exportable types for attributes which aren't inferred:
export type AttackerConfig = {
	entityState: {},
	name: string,

	humanoid: Model?,
	breathRate: number?,
	desiredTargetsAmount: number?,
	maxTargetDistance: number?,
	canBeTargetted: ((Player) -> boolean)?,
	spawnLocation: Vector3?,
	attackableDistance: number?,
	speed: number?,
}

return Attacker
