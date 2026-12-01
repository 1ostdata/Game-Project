-- ModeHub client entry point (Milestone 2: hub, Ringfall, sandbox fixture).
local folder = script.Parent
local Controller = require(folder:WaitForChild("Controller"))
local CameraRig = require(folder:WaitForChild("CameraRig"))
local Presentation = require(folder:WaitForChild("Presentation"))
local TelemetryHUD = require(folder:WaitForChild("TelemetryHUD"))
local HubUI = require(folder:WaitForChild("HubUI"))

Controller.start()
CameraRig.start(Controller)
Presentation.start(Controller)
TelemetryHUD.start(Controller)
HubUI.start(Controller)
require(folder:WaitForChild("CooldownHUD")).start(Controller)
