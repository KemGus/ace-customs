-- The custom engine editor in the ACE menu (Mobility - Engines - Custom / Saved).
--
-- The editor is generated from ACE.MotorTypes[Type].Params: a number is a slider (Min, Max, Step,
-- Unit), an enum a combo of its Options, a bool a checkbox, and Desc is the tooltip. There is no
-- per-type code here. Spawning is the ACE menu tool's left click: the design (Params only) is sent
-- to the server as it is edited, and the server clamps and validates it before the tool uses it
-- (lua/ace/server/sv_ace_engine_custom.lua). The stats shown come from ACE.EngineSpec.Resolve, the
-- same code the server runs. Pure logic is in lua/ace/shared/mobility/engine_editor.lua.

ACE = ACE or {}

-- The pure half (engine_editor.lua) is loaded later by sh_mobility and adds to this same table.
ACE.EngineEditor = ACE.EngineEditor or {}
local Editor = ACE.EngineEditor

local SaveDir      = "ace/engines"
local UploadDelay  = 0.2
local MaxJsonBytes = 4096

-- The design being edited; kept while the menu is closed. Nil until the editor is first opened.
Editor.Params   = Editor.Params
Editor.SaveName = Editor.SaveName or ""

local CustomPage, SavedPage

local function Panel()
	return IsValid( acemenupanel ) and acemenupanel or nil
end

local function CopyParams( Params )
	return istable( Params ) and table.Copy( Params ) or nil
end

--- Sends the current design to the server. The tool spawns from what the server last accepted.
function Editor.Upload()
	local Params = Editor.Params
	if not Params then return end

	local Json = util.TableToJSON( Params )
	if not Json or #Json > MaxJsonBytes then return end

	net.Start( "ACE_EngineCustomParams" )
		net.WriteUInt( #Json, 16 )
		net.WriteData( Json, #Json )
	net.SendToServer()
end

-- Uploads shortly after the last change, so dragging a slider is one message.
local function QueueUpload()
	timer.Create( "ACE_EngineEditorUpload", UploadDelay, 1, Editor.Upload )
end

--- The saved designs.
-- @return table Sorted names, without the extension.
function Editor.List()
	local Names = {}
	for _, FileName in ipairs( ( file.Find( SaveDir .. "/*.json", "DATA" ) ) ) do
		Names[#Names + 1] = FileName:sub( 1, -6 )
	end
	table.sort( Names, function( A, B ) return A:lower() < B:lower() end )
	return Names
end

--- Saves a design as data/ace/engines/<name>.json, holding { Params = ... } only.
-- @param Name string Name the player typed; it is sanitised.
-- @param Params table The design.
-- @return boolean Success.
-- @return string Message for the player.
function Editor.SaveDesign( Name, Params )
	local Clean = Editor.SanitiseName( Name )
	if not Clean then return false, "Type a name for the design first." end
	if not istable( Params ) then return false, "There is no design to save." end

	file.CreateDir( "ace" )
	file.CreateDir( SaveDir )
	file.Write( SaveDir .. "/" .. Clean .. ".json", util.TableToJSON( { Params = Params }, true ) )

	if not file.Exists( SaveDir .. "/" .. Clean .. ".json", "DATA" ) then return false, "The design could not be written." end
	return true, "Saved as " .. Clean .. "."
end

--- Reads a saved design.
-- @param Name string File name without the extension.
-- @return table|nil Clean Params, or nil with the reason as the second value.
-- @return string|nil Why not.
function Editor.LoadDesign( Name )
	local Clean = Editor.SanitiseName( Name )
	if not Clean then return nil, "No design selected." end

	local Json = file.Read( SaveDir .. "/" .. Clean .. ".json", "DATA" )
	if not Json then return nil, "That design no longer exists." end

	local Data = util.JSONToTable( Json )
	local Raw = istable( Data ) and Data.Params
	if not istable( Raw ) then return nil, "That file is not an engine design." end

	local Params = ACE.EngineSpec.ClampParams( Raw )
	if not Params then return nil, "The motor type " .. tostring( Raw.Type ) .. " is not available." end

	return Params
end

--- Deletes a saved design.
-- @param Name string File name without the extension.
-- @return boolean Success.
-- @return string Message for the player.
function Editor.DeleteDesign( Name )
	local Clean = Editor.SanitiseName( Name )
	if not Clean or not file.Exists( SaveDir .. "/" .. Clean .. ".json", "DATA" ) then return false, "That design no longer exists." end

	file.Delete( SaveDir .. "/" .. Clean .. ".json" )
	return true, "Deleted " .. Clean .. "."
end

--- Makes a design the one being edited and sends it to the server.
-- @param Params table Params (clamped here).
-- @return boolean Whether it was taken.
function Editor.SetParams( Params )
	local Clean = istable( Params ) and ACE.EngineSpec.ClampParams( Params ) or nil
	if not Clean then return false end

	Editor.Params = Clean
	Editor.Upload()
	return true
end

-- Shows a page of the editor in the menu, as clicking its tree node would.
local function Show( Page )
	local Menu = Panel()
	if not Menu then return end

	RunConsoleCommand( "acemenu_type", "Engines" )
	Menu:UpdateDisplay( Page )
end

local function Message( Key, Text )
	local Menu = Panel()
	if not Menu or not Menu.CData or not Menu.CustomDisplay then return end

	Menu:CPanelText( Key, Text )
	local Label = Menu.CData[Key .. "_text"]
	if IsValid( Label ) then
		Label:SetText( Text )
		Label:SizeToContentsY()
	end
	Menu.CustomDisplay:InvalidateLayout()
end

-- Which editor sections are open, by name; kept across rebuilds. Sections start open.
Editor.Expanded = Editor.Expanded or {}

-- Wrapped help labels correct their own height every frame, but the rows that contain
-- them only re-measure when invalidated - and nothing invalidates them after the first
-- build, so a width change (the scrollbar appearing) leaves rows overlapping forever.
-- While a generated page is shown, re-lay the chain out a few times a second.
local function DeepRelayout( Pnl )
	if not IsValid( Pnl ) then return end
	Pnl:InvalidateLayout( true )
	for _, Child in ipairs( Pnl:GetChildren() ) do
		DeepRelayout( Child )
	end
end

-- DForm seats a two-control row's label inside the row padding (y=10) but the control
-- itself at raw y=0, so combos float above their labels. Level them after AddItem.
local function LevelRow( Control )
	Control:SetPos( 110, 10 )
end

local function RelayoutWhileShown( Page )
	local Menu = Panel()
	if not Menu or not Menu.CustomDisplay then return end
	timer.Create( "ACE_EngineEditorRelayout", 0.25, 0, function()
		local M = Panel()
		if not M or M.ActiveDisplayTable ~= Page or not IsValid( M.CustomDisplay ) then
			timer.Remove( "ACE_EngineEditorRelayout" )
			return
		end
		DeepRelayout( M.CustomDisplay )
	end )
end

-- Rebuilds the page on the next frame, keeping the scroll position: used when a choice changes
-- which fields apply, so hidden fields disappear and limits narrow.
local function Rebuild()
	local Menu = Panel()
	local Bar = Menu and IsValid( Menu.CustomDisplay ) and Menu.CustomDisplay.VBar
	local Scroll = IsValid( Bar ) and Bar:GetScroll() or 0

	timer.Simple( 0, function()
		if not Panel() or Panel().ActiveDisplayTable ~= CustomPage then return end
		Show( CustomPage )
		timer.Simple( 0, function()
			local Now = Panel()
			local NewBar = Now and IsValid( Now.CustomDisplay ) and Now.CustomDisplay.VBar
			if IsValid( NewBar ) then NewBar:SetScroll( Scroll ) end
		end )
	end )
end

-- The stock engine panel (model, stats, torque and power graph, how it is modelled) for a resolved Spec.
local function ShowSpec( Spec )
	local Table = table.Copy( Spec )
	Table.id       = "ace_custom"
	Table.torque   = math.Round( Spec.torque or 0 )
	Table.weight   = math.Round( Spec.weight or 0 )
	Table.idlerpm  = math.Round( Spec.idlerpm or 0 )
	Table.limitrpm = math.Round( Spec.limitrpm or 0 )
	Table.desc     = string.format( "%s, %.2f L displacement.", Editor.LayoutLabel and Editor.LayoutLabel( Editor.Params ) or "", Spec.displacement or 0 )

	local Ok, Err = pcall( ACE.EngineGUI_Update, Table )
	if not Ok then ErrorNoHalt( "ACE engine editor: the stats panel failed: " .. tostring( Err ) .. "\n" ) end
end

local DiagramLine  = Color( 40, 40, 40 )
local DiagramFill  = Color( 175, 185, 195 )
local DiagramGas   = Color( 255, 170, 90 )
local DiagramBack  = Color( 245, 245, 245 )
local DiagramLabel = Color( 20, 20, 20 )
local DiagramBank  = { Color( 90, 140, 210 ), Color( 210, 120, 80 ), Color( 110, 170, 100 ) }

local function Arrow( X1, Y1, X2, Y2 )
	surface.DrawLine( X1, Y1, X2, Y2 )
	surface.DrawLine( X1 - 3, Y1, X1 + 3, Y1 )
	surface.DrawLine( X2 - 3, Y2, X2 + 3, Y2 )
end

-- One cylinder in section (bore, stroke and compression to scale, piston turning) and the layout
-- seen from above. Reads Editor.Params every frame, so it follows the sliders.
local function Diagram()
	local Box = vgui.Create( "DPanel" )
	Box:SetTall( 230 )
	Box:SetTooltip( "Left: one cylinder cut in half, to scale. The orange gap is the compressed charge. Right: the cylinders seen from above." )

	function Box:Paint( W, H )
		draw.RoundedBox( 4, 0, 0, W, H, DiagramBack )
		local P = Editor.Params
		if not P or P.Type ~= "Piston" or not Editor.CrankGeometry then return end

		local G = Editor.CrankGeometry( P, RealTime() * 2 )
		local Skirt  = 0.6 * G.Bore
		local MinY   = G.Head
		local MaxY   = G.Bottom + 0.25 * G.Stroke
		local HalfW  = math.max( G.Bore / 2, G.Crank * 1.3 )

		local Left   = W * 0.6
		local Scale  = math.min( ( Left - 115 ) / ( 2 * HalfW ), ( H - 30 ) / ( MaxY - MinY ) )
		local CX     = 95 + HalfW * Scale
		local function Y( Mm ) return 34 + ( Mm - MinY ) * Scale end
		local HalfB  = G.Bore / 2 * Scale

		-- Liner and head.
		local LinerBottom = Y( G.Crown + G.Stroke + Skirt )
		surface.SetDrawColor( DiagramLine )
		surface.DrawLine( CX - HalfB - 3, Y( G.Head ), CX + HalfB + 3, Y( G.Head ) )
		surface.DrawLine( CX - HalfB, Y( G.Head ), CX - HalfB, LinerBottom )
		surface.DrawLine( CX + HalfB, Y( G.Head ), CX + HalfB, LinerBottom )

		-- Charge, piston, rod, crank.
		surface.SetDrawColor( DiagramGas )
		surface.DrawRect( CX - HalfB + 1, Y( G.Head ) + 1, HalfB * 2 - 2, math.max( Y( G.Crown ) - Y( G.Head ) - 1, 0 ) )
		surface.SetDrawColor( DiagramFill )
		surface.DrawRect( CX - HalfB + 1, Y( G.Crown ), HalfB * 2 - 2, Skirt * Scale )
		surface.SetDrawColor( DiagramLine )
		surface.DrawOutlinedRect( CX - HalfB + 1, Y( G.Crown ), HalfB * 2 - 2, Skirt * Scale )
		surface.DrawLine( CX, Y( G.Wrist ), CX + G.CrankPinX * Scale, Y( G.CrankPinY ) )
		surface.DrawCircle( CX, Y( 0 ), math.max( G.Crank * Scale, 2 ), DiagramLine.r, DiagramLine.g, DiagramLine.b, 255 )
		surface.DrawCircle( CX + G.CrankPinX * Scale, Y( G.CrankPinY ), 3, DiagramLine.r, DiagramLine.g, DiagramLine.b, 255 )

		-- Bore across the top, stroke down the side (crown at top to crown at bottom dead centre).
		local Top = G.Head + G.Clearance -- crown at top dead centre
		Arrow( CX - HalfB, Y( G.Head ) - 8, CX + HalfB, Y( G.Head ) - 8 )
		draw.SimpleText( string.format( "Bore %.1f mm", G.Bore ), "DermaDefault", CX, Y( G.Head ) - 9, DiagramLabel, TEXT_ALIGN_CENTER, TEXT_ALIGN_BOTTOM )
		local SX = CX - HalfW * Scale - 12
		surface.SetDrawColor( DiagramLine )
		surface.DrawLine( SX, Y( Top ), SX, Y( Top + G.Stroke ) )
		surface.DrawLine( SX - 3, Y( Top ), SX + 3, Y( Top ) )
		surface.DrawLine( SX - 3, Y( Top + G.Stroke ), SX + 3, Y( Top + G.Stroke ) )
		draw.SimpleText( "Stroke", "DermaDefault", SX - 5, Y( Top + G.Stroke / 2 ) - 7, DiagramLabel, TEXT_ALIGN_RIGHT, TEXT_ALIGN_CENTER )
		draw.SimpleText( string.format( "%.1f mm", G.Stroke ), "DermaDefault", SX - 5, Y( Top + G.Stroke / 2 ) + 7, DiagramLabel, TEXT_ALIGN_RIGHT, TEXT_ALIGN_CENTER )

		-- Layout from above.
		local Plan = Editor.CylinderPlan( P.Layout, Editor.CylinderCount( P ) )
		local PX0, PW = Left + 10, W - Left - 20
		local MinX, MaxX, MinPY, MaxPY = math.huge, -math.huge, math.huge, -math.huge
		for _, Pt in ipairs( Plan.Points ) do
			MinX, MaxX = math.min( MinX, Pt.X ), math.max( MaxX, Pt.X )
			MinPY, MaxPY = math.min( MinPY, Pt.Y ), math.max( MaxPY, Pt.Y )
		end
		local Cell = math.min( PW / ( MaxX - MinX + 1.6 ), ( H - 60 ) / ( MaxPY - MinPY + 1.6 ), 40 )
		local MX, MY = PX0 + PW / 2, H / 2 - 5
		for _, Pt in ipairs( Plan.Points ) do
			local Col = DiagramBank[( ( Pt.Bank or 1 ) - 1 ) % #DiagramBank + 1]
			local X = MX + ( Pt.X - ( MinX + MaxX ) / 2 ) * Cell
			local PY = MY + ( Pt.Y - ( MinPY + MaxPY ) / 2 ) * Cell
			draw.RoundedBox( Cell * 0.4, X - Cell * 0.4, PY - Cell * 0.4, Cell * 0.8, Cell * 0.8, Col )
		end
		draw.SimpleText( Editor.LayoutLabel( P ), "DermaDefaultBold", MX, H - 12, DiagramLabel, TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER )
	end

	return Box
end

-- The editor page, generated from the selected motor type's Params.
local function BuildCustomPage()
	local Menu = Panel()
	if not Menu then return end

	Menu.CustomDisplay:EnableVerticalScrollbar( true )
	Menu:CPanelText( "EdHeader", "Custom engine", "DermaDefaultBold" )

	local Types = Editor.TypeList()
	if #Types == 0 then
		Menu:CPanelText( "EdNone", "There are no motor types registered, so a custom engine can't be designed yet. Motor types are added by ACE or by addons." )
		Menu.CustomDisplay:PerformLayout()
		return
	end

	if not Editor.Params or not ACE.MotorTypes[Editor.Params.Type] then
		Editor.Params = Editor.NewParams( Types[1].Id )
	end

	local Params = Editor.Params
	local Def = ACE.MotorTypes[Params.Type]

	Menu:CPanelText( "EdHelp", "Left click with the ACE menu tool to place this engine, or on a placed engine to turn it into this one. The server checks every value, and engines that would exceed real limits are scaled down." )

	-- Motor type.
	Menu:CPanelText( "EdTypeLabel", "Motor type:", "DermaDefaultBold" )
	local TypeBox = vgui.Create( "DComboBox" )
	TypeBox:SetTall( 20 )
	for _, Entry in ipairs( Types ) do
		TypeBox:AddChoice( Entry.Name, Entry.Id, Entry.Id == Params.Type )
	end
	TypeBox.OnSelect = function( _, _, _, Id )
		if Id == Editor.Params.Type then return end

		Editor.Params = Editor.NewParams( Id )
		Editor.Upload()
		-- The page is rebuilt for the new type, so not from inside this combo's own callback.
		timer.Simple( 0, function() Show( CustomPage ) end )
	end
	Menu.CData.EdTypeBox = TypeBox
	Menu.CustomDisplay:AddItem( TypeBox )

	-- Ready-made designs to start from.
	local Presets = Editor.Presets and Editor.Presets( Params.Type ) or {}
	if #Presets > 0 then
		Menu:CPanelText( "EdPresetLabel", "Start from:", "DermaDefaultBold" )
		local PresetBox = vgui.Create( "DComboBox" )
		PresetBox:SetTall( 20 )
		PresetBox:SetValue( "Pick a real engine to start from..." )
		PresetBox:SetTooltip( "Fills every setting with a real engine's figures. Change anything you like afterwards." )
		for _, Preset in ipairs( Presets ) do PresetBox:AddChoice( Preset.Name, Preset.Params ) end
		PresetBox.OnSelect = function( _, _, _, PresetParams )
			Editor.SetParams( CopyParams( PresetParams ) )
			Rebuild()
		end
		Menu.CustomDisplay:AddItem( PresetBox )
	end

	-- The result: the same panel a stock engine shows, then this design's warnings.
	local _, First = Editor.StatsLines( Params )
	if istable( First ) then
		ShowSpec( First )
	else
		Menu:CPanelText( "EdStatsFail", First )
	end
	Menu:CPanelText( "EdWarn", "" )

	local function RefreshStats()
		if not Panel() or Panel().ActiveDisplayTable ~= CustomPage then return end
		local Lines, Spec = Editor.StatsLines( Editor.Params )
		if Lines and istable( Spec ) then ShowSpec( Spec ) end

		local Warnings = istable( Spec ) and Editor.Warnings( Spec ) or {}
		Message( "EdWarn", #Warnings > 0 and ( "Note: " .. table.concat( Warnings, "\nNote: " ) ) or "" )
	end

	-- Slider moves only update the numbers, at most every RefreshDelay; a choice that can change
	-- which fields apply rebuilds the page.
	local function Changed( Structural )
		QueueUpload()
		if Structural then
			Editor.Params = ACE.EngineSpec.ClampParams( Editor.Params ) or Editor.Params
			Rebuild()
			return
		end
		timer.Create( "ACE_EngineEditorRefresh", 0.1, 1, RefreshStats )
	end

	-- Only piston engines have a mechanism diagram; an empty box is worse than none.
	if Params.Type == "Piston" then
		Menu.CustomDisplay:AddItem( Diagram() )
	end

	-- Fields, one collapsible section per Group, only those that apply to this design.
	local States = Editor.States( Params.Type, Params )

	for _, Section in ipairs( Editor.Sections( Params.Type ) ) do
		local Form = vgui.Create( "DForm" )
		Form:SetName( Section.Name )
		Form:SetExpanded( Editor.Expanded[Section.Name] ~= false )
		Form.OnToggle = function( _, Open ) Editor.Expanded[Section.Name] = Open end
		if Section.Help then Form:Help( Section.Help ) end

		for _, Field in ipairs( Section.Fields ) do
			local Name, State = Field.Name, States[Field.Name]
			local Title = Field.Title or Name

			if State == false then
				-- Does not apply to this design (e.g. cylinders on a single, boost on an NA engine).
			elseif Field.Kind == "number" then
				local Step = State.Step or Field.Step
				local Slider = vgui.Create( "DNumSlider" )
				Slider:SetText( Title .. ( Field.Unit and ( " (" .. Field.Unit .. ")" ) or "" ) )
				Slider:SetDark( true )
				Slider:SetMinMax( State.Min or Field.Min or 0, State.Max or Field.Max or math.max( 1, ( Field.Default or 1 ) * 2 ) )
				Slider:SetDecimals( Editor.DecimalsFor( Step ) )
				Slider:SetValue( Params[Name] or Field.Default or 0 )
				if Field.Desc then Slider:SetTooltip( Field.Desc ) end
				Slider.OnValueChanged = function( _, Value )
					-- Show the value that is used: a 0-decimal slider prints 6.5 as "6" while it snaps to 7.
					local Fitted = ACE.EngineSpec.FitValue( Field, { Min = State.Min, Max = State.Max, Step = Step }, Value )
					if Fitted ~= Value then Slider:SetValue( Fitted ) return end
					if Editor.Params[Name] == Fitted then return end
					Editor.Params[Name] = Fitted
					Changed( false )
				end
				Form:AddItem( Slider )

			elseif Field.Kind == "enum" then
				local Label = vgui.Create( "DLabel" )
				Label:SetText( Title .. ( Field.Unit and ( " (" .. Field.Unit .. ")" ) or "" ) .. ":" )
				Label:SetDark( true )
				if Field.Desc then
					Label:SetTooltip( Field.Desc )
					Label:SetMouseInputEnabled( true )
				end

				local Box = vgui.Create( "DComboBox" )
				Box:SetTall( 20 )
				for _, Option in ipairs( State.Options or Field.Options or {} ) do
					local Text = Field.Labels and Field.Labels[Option] or tostring( Option )
					Box:AddChoice( Text, Option, Option == Params[Name] )
				end
				if Field.Desc then Box:SetTooltip( Field.Desc ) end
				Box.OnSelect = function( _, _, _, Option )
					if Editor.Params[Name] == Option then return end
					Editor.Params[Name] = Option
					Changed( true )
				end
				-- DForm seats the right-hand control at x=110 without sizing it; the label
				-- column is fixed at 100, so the combo takes the rest of the row.
				Box:SetSize( 130, 20 )
				Form:AddItem( Label, Box )
				LevelRow( Box )

			elseif Field.Kind == "bool" then
				local Check = vgui.Create( "DCheckBoxLabel" )
				Check:SetText( Title )
				Check:SetDark( true )
				Check:SetValue( Params[Name] == true )
				if Field.Desc then Check:SetTooltip( Field.Desc ) end
				Check.OnChange = function( _, Value )
					if Editor.Params[Name] == ( Value and true or false ) then return end
					Editor.Params[Name] = Value and true or false
					Changed( true )
				end
				Form:AddItem( Check )
			end

			if State ~= false and Field.Help then Form:ControlHelp( Field.Help ) end
		end

		Menu.CustomDisplay:AddItem( Form )
	end

	RefreshStats()
	RelayoutWhileShown( CustomPage )

	-- Defaults and saving.
	local Reset = vgui.Create( "DButton" )
	Reset:SetText( "Reset to defaults" )
	Reset:SetTall( 22 )
	Reset.DoClick = function()
		Editor.Params = Editor.NewParams( Editor.Params.Type )
		Editor.Upload()
		Show( CustomPage )
	end
	Menu.CustomDisplay:AddItem( Reset )

	Menu:CPanelText( "EdSaveHeader", "Save this design:", "DermaDefaultBold" )
	local NameBox = vgui.Create( "DTextEntry" )
	NameBox:SetTall( 22 )
	NameBox:SetPlaceholderText( "Design name" )
	NameBox:SetUpdateOnType( true )
	NameBox:SetText( Editor.SaveName )
	NameBox.OnValueChange = function( _, Value ) Editor.SaveName = Value end
	Menu.CustomDisplay:AddItem( NameBox )

	local Save = vgui.Create( "DButton" )
	Save:SetText( "Save" )
	Save:SetTall( 22 )
	Save.DoClick = function()
		local _, Msg = Editor.SaveDesign( NameBox:GetValue(), Editor.Params )
		Message( "EdSaveMsg", Msg )
	end
	Menu.CustomDisplay:AddItem( Save )
	Menu:CPanelText( "EdSaveMsg", "Saved designs are listed under Saved." )

	Menu.CustomDisplay:PerformLayout()

	-- The server's copy now matches what the editor shows.
	Editor.Upload()
end

-- The list of saved designs, with Load and Delete.
local function BuildSavedPage()
	local Menu = Panel()
	if not Menu then return end

	Menu:CPanelText( "SvHeader", "Saved engine designs", "DermaDefaultBold" )

	local Names = Editor.List()
	if #Names == 0 then
		Menu:CPanelText( "SvNone", "No saved designs yet. Save one from Custom - New custom engine." )
		Menu.CustomDisplay:PerformLayout()
		return
	end

	Menu:CPanelText( "SvHelp", "Select a design, then Load to edit it and place it with the ACE menu tool. Double click also loads." )

	local ListView = vgui.Create( "DListView" )
	ListView:SetMultiSelect( false )
	ListView:SetTall( 170 )
	ListView:AddColumn( "Design" )
	for _, Name in ipairs( Names ) do ListView:AddLine( Name ) end
	Menu.CustomDisplay:AddItem( ListView )

	local function Selected()
		local Line = ListView:GetSelectedLine() and ListView:GetLine( ListView:GetSelectedLine() )
		return Line and Line:GetColumnText( 1 )
	end

	local function Load( Name )
		local Params, Why = Editor.LoadDesign( Name )
		if not Params then Message( "SvMsg", Why ) return end

		Editor.SaveName = Name
		Editor.SetParams( Params )
		Show( CustomPage )
	end

	ListView.DoDoubleClick = function( _, _, Line ) Load( Line:GetColumnText( 1 ) ) end

	local LoadButton = vgui.Create( "DButton" )
	LoadButton:SetText( "Load" )
	LoadButton:SetTall( 22 )
	LoadButton.DoClick = function() Load( Selected() ) end
	Menu.CustomDisplay:AddItem( LoadButton )

	local DeleteButton = vgui.Create( "DButton" )
	DeleteButton:SetText( "Delete" )
	DeleteButton:SetTall( 22 )
	DeleteButton.DoClick = function()
		local Name = Selected()
		if not Name then Message( "SvMsg", "Select a design first." ) return end

		-- Two clicks: the first arms the button.
		if DeleteButton.Armed ~= Name then
			DeleteButton.Armed = Name
			DeleteButton:SetText( "Click again to delete " .. Name )
			return
		end

		local _, Msg = Editor.DeleteDesign( Name )
		Show( SavedPage )
		Message( "SvMsg", Msg )
	end
	Menu.CustomDisplay:AddItem( DeleteButton )

	Menu:CPanelText( "SvMsg", "" )
	Menu.CustomDisplay:PerformLayout()
end

-- The design-by-targets page: the player states what the engine must do, the solver picks the
-- settings. A chosen design is copied into the advanced editor, where every value can still be
-- changed - design mode is a starting point, not a separate kind of engine.
local DesignPage

-- The priority sliders the solver understands, in display order.
local Priorities = {
	{ Key = "Size",        Label = "Small size",      Tip = "How much a compact engine matters. High: small engines are preferred even when they cost or wear more." },
	{ Key = "Weight",      Label = "Low weight",      Tip = "How much a light engine matters." },
	{ Key = "Price",       Label = "Low price",       Tip = "How much a cheap, simple engine matters." },
	{ Key = "Efficiency",  Label = "Fuel efficiency", Tip = "How much low fuel consumption matters." },
	{ Key = "Reliability", Label = "Reliability",     Tip = "How much a durable, unstressed engine matters." },
}

-- The targets as the player last set them; kept while the menu is closed.
Editor.DesignTargets = Editor.DesignTargets or {
	Type = "Piston", Power = 200,
	UseTorque = false, Torque = 400,
	UseBand = false, RpmMin = 1500, RpmMax = 5000,
	Fuel = "", Aspiration = "",
	Layout = "", Cylinders = 0,
	Sliders = { Size = 0.5, Weight = 0.5, Price = 0.5, Efficiency = 0.5, Reliability = 0.5 },
}

-- Types the solver can actually design for: its own piston search, or a motor type that seeds itself.
local function DesignableTypes()
	local Out = {}
	for _, Entry in ipairs( Editor.TypeList() ) do
		local Def = ACE.MotorTypes[Entry.Id]
		if Entry.Id == "Piston" or ( Def and Def.Design and type( Def.Design.Options ) == "function" ) then
			Out[#Out + 1] = Entry
		end
	end
	return Out
end

-- Reads the design target controls into the solver's target table.
local function GatherTargets()
	local T = Editor.DesignTargets
	-- The draft carries horsepower because nobody thinks in kW; the solver works in kW.
	local Targets = {
		Type  = T.Type,
		Power = ( T.Power or 0 ) / 1.34102,
		Sliders = table.Copy( T.Sliders ),
	}
	if T.UseTorque then Targets.Torque = T.Torque end
	if T.UseBand then
		Targets.RpmMin = T.RpmMin
		Targets.RpmMax = T.RpmMax
	end
	-- Fuel and aspiration only exist on motor types that have those parameters; sending them
	-- to a type that doesn't (a turbine is always multifuel) makes the solver reject them.
	local Def = ACE.MotorTypes and ACE.MotorTypes[T.Type]
	local Has = {}
	for _, Field in ipairs( Def and Def.Params or {} ) do Has[Field.Name] = true end
	if Has.Fuel and T.Fuel and T.Fuel ~= "" then Targets.Fuel = T.Fuel end
	if Has.Aspiration and T.Aspiration and T.Aspiration ~= "" then Targets.Aspiration = T.Aspiration end
	if Has.Layout and T.Layout and T.Layout ~= "" then
		Targets.Fixed = Targets.Fixed or {}
		Targets.Fixed.Layout = T.Layout
	end
	if Has.Cylinders and T.Layout ~= "Single" and ( T.Cylinders or 0 ) > 0 then
		Targets.Fixed = Targets.Fixed or {}
		Targets.Fixed.Cylinders = T.Cylinders
	end
	return Targets
end

local function TargetSlider( Form, Text, Min, Max, Default, Get, Set, Tip )
	local Slider = vgui.Create( "DNumSlider" )
	Slider:SetText( Text )
	Slider:SetDark( true )
	Slider:SetMinMax( Min, Max )
	Slider:SetDecimals( 0 )
	Slider:SetValue( Get() or Default )
	if Tip then Slider:SetTooltip( Tip ) end
	Slider.OnValueChanged = function( _, Value ) Set( math.floor( Value + 0.5 ) ) end
	Form:AddItem( Slider )
	return Slider
end

local function BuildDesignPage()
	local Menu = Panel()
	if not Menu then return end

	Menu.CustomDisplay:EnableVerticalScrollbar( true )
	Menu:CPanelText( "DeHeader", "Design an engine by targets", "DermaDefaultBold" )

	local Types = DesignableTypes()
	if #Types == 0 then
		Menu:CPanelText( "DeNone", "No motor type can be designed by targets yet. Use New custom engine to pick every setting yourself." )
		Menu.CustomDisplay:PerformLayout()
		return
	end

	Menu:CPanelText( "DeHelp", "Say what the engine must do; the solver works out the settings. Pick one of the closest designs to load it into the editor, where every value can still be adjusted." )

	local T = Editor.DesignTargets
	if not ACE.MotorTypes[T.Type] then T.Type = Types[1].Id end

	-- Motor type.
	Menu:CPanelText( "DeTypeLabel", "Motor type:", "DermaDefaultBold" )
	local TypeBox = vgui.Create( "DComboBox" )
	TypeBox:SetTall( 20 )
	for _, Entry in ipairs( Types ) do
		TypeBox:AddChoice( Entry.Name, Entry.Id, Entry.Id == T.Type )
	end
	TypeBox.OnSelect = function( _, _, _, Id ) T.Type = Id end
	Menu.CustomDisplay:AddItem( TypeBox )

	-- Targets.
	local TargetForm = vgui.Create( "DForm" )
	TargetForm:SetName( "Targets" )
	TargetForm:DockMargin( 0, 4, 0, 0 )

	local PowerSlider = TargetSlider( TargetForm, "Power (hp)", 10, 2700, 200,
		function() return T.Power end, function( V ) T.Power = V end,
		"The power the engine must make. This is the one target that is always required." )
	do
		-- The solver and the engine docs work in kW; mirror the conversion live.
		local Base = PowerSlider.OnValueChanged
		PowerSlider.OnValueChanged = function( Self, Value )
			Base( Self, Value )
			Self:SetText( string.format( "Power (hp) = %d kW", math.floor( Value / 1.34102 + 0.5 ) ) )
		end
		PowerSlider:OnValueChanged( T.Power or 200 )
	end

	local TorqueCheck = vgui.Create( "DCheckBoxLabel" )
	TorqueCheck:SetText( "Torque must be at least:" )
	TorqueCheck:SetDark( true )
	TorqueCheck:SetValue( T.UseTorque )
	TorqueCheck:SetTooltip( "Off: any torque is fine. On: designs that fall short score worse." )
	TorqueCheck.OnChange = function( _, Value ) T.UseTorque = Value and true or false end
	TargetForm:AddItem( TorqueCheck )

	local TorqueSlider = TargetSlider( TargetForm, "Torque (Nm)", 20, 8000, 400,
		function() return T.Torque end, function( V ) T.Torque = V end )
	do
		local Base = TorqueSlider.OnValueChanged
		TorqueSlider.OnValueChanged = function( Self, Value )
			Base( Self, Value )
			Self:SetText( string.format( "Torque (Nm) = %d lb-ft", math.floor( Value * 0.737562 + 0.5 ) ) )
		end
		TorqueSlider:OnValueChanged( T.Torque or 400 )
	end

	local BandCheck = vgui.Create( "DCheckBoxLabel" )
	BandCheck:SetText( "Power band between these rpm:" )
	BandCheck:SetDark( true )
	BandCheck:SetValue( T.UseBand )
	BandCheck:SetTooltip( "The rev range the engine should pull in. A low band means a slow-torquey engine, a high band a peaky one." )
	BandCheck.OnChange = function( _, Value ) T.UseBand = Value and true or false end
	TargetForm:AddItem( BandCheck )

	TargetSlider( TargetForm, "Band from (rpm)", 200, 20000, 1500,
		function() return T.RpmMin end, function( V ) T.RpmMin = V end )
	TargetSlider( TargetForm, "Band to (rpm)", 300, 30000, 5000,
		function() return T.RpmMax end, function( V ) T.RpmMax = V end )

	-- Fuel and aspiration preferences; empty means the solver may choose.
	local function OptionalCombo( Title, Options, Get, Set )
		local Label = vgui.Create( "DLabel" )
		Label:SetText( Title )
		Label:SetDark( true )
		local Box = vgui.Create( "DComboBox" )
		Box:SetTall( 20 )
		Box:AddChoice( "Any", "" )
		for _, Option in ipairs( Options ) do
			Box:AddChoice( Option, Option, Get() == Option )
		end
		if Get() == "" then Box:SetValue( "Any" ) end
		Box.OnSelect = function( _, _, _, Value ) Set( Value or "" ) end
		TargetForm:AddItem( Label, Box )
		Box:SetSize( 130, 20 )
		LevelRow( Box )
		return Box
	end

	OptionalCombo( "Fuel:", { "Petrol", "Diesel", "Multifuel" },
		function() return T.Fuel end, function( V ) T.Fuel = V end )
	OptionalCombo( "Aspiration:", { "NA", "Turbo", "Supercharged" },
		function() return T.Aspiration end, function( V ) T.Aspiration = V end )

	-- Block configuration; empty means the solver may choose. The letters are the param values,
	-- the labels what the player knows them as.
	do
		local Label = vgui.Create( "DLabel" )
		Label:SetText( "Layout:" )
		Label:SetDark( true )
		local Box = vgui.Create( "DComboBox" )
		Box:SetTall( 20 )
		Box:AddChoice( "Any", "" )
		for _, Choice in ipairs( {
			{ "I", "Inline" }, { "V", "V" }, { "B", "Boxer" }, { "W", "W" }, { "R", "Radial" }, { "Single", "Single cylinder" },
		} ) do
			Box:AddChoice( Choice[2], Choice[1], T.Layout == Choice[1] )
		end
		if T.Layout == "" then Box:SetValue( "Any" ) end
		Box.OnSelect = function( _, _, _, Value ) T.Layout = Value or "" end
		TargetForm:AddItem( Label, Box )
		Box:SetSize( 130, 20 )
		LevelRow( Box )
		Box:SetTooltip( "How the cylinders are arranged. Leave on Any and the solver picks whatever scores best - which can be a radial where you never wanted one." )
	end

	do
		local Label = vgui.Create( "DLabel" )
		Label:SetText( "Cylinders:" )
		Label:SetDark( true )
		local Box = vgui.Create( "DComboBox" )
		Box:SetTall( 20 )
		Box:AddChoice( "Any", 0 )
		for N = 1, 16 do
			Box:AddChoice( tostring( N ), N, T.Cylinders == N )
		end
		if ( T.Cylinders or 0 ) == 0 then Box:SetValue( "Any" ) end
		Box.OnSelect = function( _, _, _, Value ) T.Cylinders = tonumber( Value ) or 0 end
		TargetForm:AddItem( Label, Box )
		Box:SetSize( 130, 20 )
		LevelRow( Box )
		Box:SetTooltip( "Exact cylinder count, e.g. 8 for a V8. Has to fit the layout: V and boxer take even counts, a W 8, 12 or 16, a radial odd counts." )
	end

	Menu.CustomDisplay:AddItem( TargetForm )

	-- Priorities.
	local PrioForm = vgui.Create( "DForm" )
	PrioForm:SetName( "Priorities" )
	PrioForm:DockMargin( 0, 4, 0, 0 )
	for _, Priority in ipairs( Priorities ) do
		local Slider = vgui.Create( "DNumSlider" )
		Slider:SetText( Priority.Label )
		Slider:SetDark( true )
		Slider:SetMinMax( 0, 1 )
		Slider:SetDecimals( 2 )
		Slider:SetValue( T.Sliders[Priority.Key] or 0.5 )
		Slider:SetTooltip( Priority.Tip )
		Slider.OnValueChanged = function( _, Value ) T.Sliders[Priority.Key] = math.Round( Value, 2 ) end
		PrioForm:AddItem( Slider )
	end
	PrioForm:ControlHelp( "How much each quality matters, from 0 (ignore it) to 1 (care a lot)." )
	Menu.CustomDisplay:AddItem( PrioForm )

	Menu:CPanelText( "DeMsg", "" )

	local Go = vgui.Create( "DButton" )
	Go:SetText( "Design" )
	Go:SetTall( 24 )
	Go:SetTooltip( "Runs the solver in the background; the designs appear here when it finishes." )
	Menu.CustomDisplay:AddItem( Go )

	-- The results list, filled by the Design button.
	local ResultsPanel = vgui.Create( "DPanel" )
	ResultsPanel:SetPaintBackground( false )
	ResultsPanel.Items = {}
	function ResultsPanel:PerformLayout()
		local Y = 0
		local W = self:GetWide()
		for _, Item in ipairs( self.Items ) do
			if IsValid( Item ) then
				-- Heights are set at creation: wrapped labels stretch themselves, the rest were
				-- sized to contents. Resizing here would collapse the wrapped ones.
				Item:SetWide( W )
				Item:SetPos( 0, Y )
				Y = Y + Item:GetTall() + 4
			end
		end
		self:SetTall( math.max( Y, 1 ) )
	end
	Menu.CustomDisplay:AddItem( ResultsPanel )

	local function ClearResults()
		for _, Item in ipairs( ResultsPanel.Items ) do
			if IsValid( Item ) then Item:Remove() end
		end
		ResultsPanel.Items = {}
	end

	local function AddResultLine( Text, Bold, Wrap )
		local Line = vgui.Create( "DLabel", ResultsPanel )
		Line:SetText( Text )
		if Bold then Line:SetFont( "DermaDefaultBold" ) end
		Line:SetDark( true )
		Line:SetWide( ResultsPanel:GetWide() )
		if Wrap then
			Line:SetWrap( true )
			Line:SetAutoStretchVertical( true )
		else
			Line:SizeToContentsY()
		end
		ResultsPanel.Items[#ResultsPanel.Items + 1] = Line
		return Line
	end

	local function AddCandidate( Index, Entry )
		local Lines, Spec = Editor.StatsLines( Entry.Params )
		local Name = istable( Spec ) and Spec.name or "design"

		local Header = AddResultLine( string.format( "%d. %s - score %d%%", Index, tostring( Name ), math.floor( ( Entry.Score or 0 ) * 100 + 0.5 ) ), true )
		Header:SetMouseInputEnabled( true )
		Header:SetTooltip( "How close this design is to the ideal answer to your targets." )

		if Lines then
			-- The first line is the name, already in the header.
			for LineIndex = 2, #Lines do
				AddResultLine( "   " .. Lines[LineIndex] )
			end
		end

		for _, Note in ipairs( Entry.Tradeoffs or {} ) do
			AddResultLine( "   - " .. tostring( Note ), false, true )
		end

		for _, Miss in ipairs( Entry.Misses or {} ) do
			AddResultLine( "   ! misses the " .. tostring( Miss ) .. " target" )
		end

		local Use = vgui.Create( "DButton", ResultsPanel )
		Use:SetText( "Use this design" )
		Use:SetTall( 22 )
		Use.DoClick = function()
			if not Editor.SetParams( CopyParams( Entry.Params ) ) then return end
			Editor.SaveName = ""
			Show( CustomPage )
		end
		ResultsPanel.Items[#ResultsPanel.Items + 1] = Use
	end

	Go.DoClick = function()
		ClearResults()

		-- A cylinder count the layout can't have would silently produce nothing: the solver
		-- enforces fixed values hard, so the search would run its thousands of resolves and
		-- return empty. Say what is wrong instead. The rule comes from the motor type's own
		-- Cylinders field so the check stays true if the counts ever change.
		if T.Layout ~= "" and T.Layout ~= "Single" and ( T.Cylinders or 0 ) > 0 then
			local Def = ACE.MotorTypes[T.Type]
			for _, Field in ipairs( Def and Def.Params or {} ) do
				if Field.Name == "Cylinders" and type( Field.Limits ) == "function" then
					local Rule = Field.Limits( { Layout = T.Layout } )
					if Rule then
						local N = T.Cylinders
						local Out = N < ( Rule.Min or 1 ) or N > ( Rule.Max or 99 )
							or ( Rule.Step or 1 ) > 1 and ( N - ( Rule.Min or 0 ) ) % Rule.Step ~= 0
						if Out then
							local Names = { I = "inline", V = "V", B = "boxer", W = "W", R = "radial" }
							Message( "DeMsg", "A " .. ( Names[T.Layout] or T.Layout ) .. " engine can't have " .. N .. " cylinders." )
							return
						end
					end
					break
				end
			end
		end

		-- The search is thousands of resolves: far too much for one frame even on a fast
		-- client. It runs inside a coroutine (the solver yields every few resolves) pumped
		-- one slice per frame, so the game never hitches; the panel fills when it finishes.
		Message( "DeMsg", "Designing..." )

		local Targets = GatherTargets()
		local Co = coroutine.create( function() return ACE.EngineDesign.Design( Targets ) end )

		timer.Create( "ACE_EngineDesignUI", 0, 0, function()
			-- The menu can close with a design in flight; nothing needs doing then.
			if not IsValid( ResultsPanel ) then
				timer.Remove( "ACE_EngineDesignUI" )
				return
			end

			local Ok, Result
			-- One resume is one solver slice (8 resolves). Fast clients spare several
			-- milliseconds a frame, so pump within a small budget instead of once.
			local Deadline = SysTime() + 0.004
			repeat
				Ok, Result = coroutine.resume( Co )
			until coroutine.status( Co ) == "dead" or not Ok or SysTime() >= Deadline

			if not Ok then
				timer.Remove( "ACE_EngineDesignUI" )
				ClearResults()
				Message( "DeMsg", "The solver failed: " .. tostring( Result ) )
				ResultsPanel:InvalidateLayout()
				return
			end
			if coroutine.status( Co ) ~= "dead" then return end
			timer.Remove( "ACE_EngineDesignUI" )
			ClearResults()

			if Result.impossible and Result.impossible.message then
				Message( "DeMsg", tostring( Result.impossible.message ) )
			elseif #( Result.best or {} ) == 0 then
				Message( "DeMsg", "No design satisfies these targets within the limits." )
			else
				Message( "DeMsg", string.format( "%d designs found (%d candidates tried). Pick one to load it into the editor.", #Result.best, Result.candidates or 0 ) )
			end

			for Index, Entry in ipairs( Result.best or {} ) do
				AddCandidate( Index, Entry )
			end
			ResultsPanel:InvalidateLayout()
			ResultsPanel:InvalidateParent( true )
		end )
	end

	Menu.CustomDisplay:PerformLayout()
	RelayoutWhileShown( DesignPage )
end

DesignPage = { id = "ace_custom", type = "Engines", name = "Design by targets", guicreate = BuildDesignPage }

-- Both pages keep the engine id ace_custom: the tool spawns whatever design the editor holds.
CustomPage = { id = "ace_custom", type = "Engines", name = "New custom engine", guicreate = BuildCustomPage }
SavedPage  = { id = "ace_custom", type = "Engines", name = "Saved designs", guicreate = BuildSavedPage }

--- Adds the Custom and Saved folders to the Engines node of the menu tree (Predefined is the stock list).
-- @param Parent Panel The Engines DTree_Node.
-- @param Icon string Item icon path.
function Editor.BuildNodes( Parent, Icon )
	local Custom = Parent:AddNode( "Custom", "icon16/wrench.png" )
	local Empty = next( ACE.MotorTypes or {} ) == nil

	local Design = Custom:AddNode( "Design by targets" .. ( Empty and " (no motor types)" or "" ), Icon )
	function Design:DoClick() Show( DesignPage ) end

	local New = Custom:AddNode( "New custom engine" .. ( Empty and " (no motor types)" or "" ), Icon )
	function New:DoClick() Show( CustomPage ) end

	local Saved = Parent:AddNode( "Saved", "icon16/disk.png" )
	function Saved:DoClick() Show( SavedPage ) end
end

-- Copy settings to ACE menu on a custom engine: load its Params and open the editor.
hook.Add( "ACE_EngineMenuPasteCustom", "ACE_EngineEditorPaste", function( Params )
	if not Editor.SetParams( CopyParams( Params ) ) then return end
	Show( CustomPage )
end )
