# WoW: Forever addon development notes

Collected 2026-11-23 against Forever 1.60.1 build 71037 (Gethe/wow-ui-source `forever` branch, commit 734f065).
Things the game client does that matter for StzxUI. Recheck after each patch.

## The client

| Fact | Detail |
|---|---|
| Interface number | `16001` |
| Client family | Modern (Midnight 12.1.x) UI code, vanilla content. Blizzard: Forever "shares Mainline WoW's UI architecture, including the vast majority of APIs available in 12.1.5". |
| Game type | `Camelot`. `WOW_PROJECT_ID == WOW_PROJECT_CAMELOT` |
| TOC suffix | `MyAddon_Forever.toc` or `MyAddon_Camelot.toc` (plain `MyAddon.toc` with 16001 also works) |
| AddOns folder | `World of Warcraft\_forever_\Interface\AddOns` (the beta used `_classic_beta_`) |

## Addon restrictions (same as retail Midnight)

- **Secret values.** In combat, encounters, PvP matches and some other moments, combat-related APIs return secret values (health, auras, cooldowns, threat, casts, tooltip text). Addon code can store them, pass them to widgets (e.g. `StatusBar:SetValue`) and show them, but cannot compare, test, index, do maths or measure their length. Test with `issecretvalue(v)`; `C_Secrets.ShouldAurasBeSecret()` says whether aura data is currently locked.
- **No combat log.** `COMBAT_LOG_EVENT_UNFILTERED` and `CombatLogGetCurrentEventInfo()` are not available to addons. Use Blizzard's built-in Damage Meter and Cooldown Manager instead of rebuilding them.
- **Chat and addon messages** are restricted inside instances/encounters. Trial accounts can't send addon messages.
- **No WeakAuras on Forever.**
- **Target markers.** `SetRaidTarget` is protected (Midnight 12.0 rules; Forever's API docs flag it `HasRestrictions`). An addon can't mark a unit itself, in or out of combat. What still works: a macro the player presses (`/tm [exists] !4`; `!` = don't toggle it off, `~` = only if unmarked) or a secure button with `type = "raidtarget"` (`marker`, `action` = set / set-unmarked / clear / toggle, `unit`). Rare Alerts uses a character macro (StzxRares) for this.
- **Macros from addons.** `CreateMacro(name, icon, body, perCharacter)` / `EditMacro(index, name, icon, body)` (nil keeps a field) are refused in combat; wait for `PLAYER_REGEN_ENABLED`. Don't create one at `PLAYER_LOGIN`: your macros may not be loaded yet (`GetMacroIndexByName` returns 0 and you'd make a duplicate); `PLAYER_ENTERING_WORLD` is safe. Body limit 255 characters. `/targetexact Name` targets only an exact name (`/tar` matches part of a name). Secure buttons on Forever still run `type = "macro"` with a `macrotext` attribute (in `SecureTemplates.lua`; retail reports say it may be refused: to confirm in game).
- **World map pins.** The map canvas (`Blizzard_MapCanvas`, load on demand with `Blizzard_WorldMap`): add a provider made from `MapCanvasDataProviderMixin` (`RefreshAllData` / `RemoveAllData`) with `WorldMapFrame:AddDataProvider`, and pins with `map:AcquirePin(template, ...)`. The pin template must exist in XML (`C_XMLUtil.GetTemplateInfo`), and its mixin must carry `MapCanvasPinMixin` when pins are made: StzxUI names its own global table in the XML and fills it in once the map has loaded. Frame levels: `PIN_FRAME_LEVEL_VIGNETTE` and friends. Waypoints: `C_Map.SetUserWaypoint(UiMapPoint.CreateFromCoordinates(mapID, x, y))`, `C_SuperTrack.SetSuperTrackedUserWaypoint(true)`.
- **Moving Blizzard's windows.** Blizzard's panel manager (`Blizzard_UIParentPanelManager`) places "UI panels" itself every time one opens or closes: the global `ShowUIPanel` / `HideUIPanel` / `UpdateUIPanelPositions` set attributes on a forbidden, local `FramePositionDelegate`, which positions the panels synchronously. So post-hooking those three globals (`hooksecurefunc`) runs after the panels are placed, and is the moment to put moved windows back. Protected windows can't be moved, scaled or re-anchored in combat: wait for `PLAYER_REGEN_ENABLED`. After `StopMovingOrSizing`, `SetUserPlaced(false)` keeps the game's layout cache out of it. Window frame names on Forever (from the `forever` branch): CharacterFrame (Camelot), PlayerSpellsFrame, SocialUIFrame, FriendsFrame, QuestLogFrame, QuestFrame, GossipFrame, MerchantFrame, MailFrame, OpenMailFrame, BankFrame, GuildBankFrame, TaxiFrame, TradeFrame, DressUpFrame, PVEFrame, LFGParentFrame, SettingsPanel, AddonList, ClassTrainerFrame, ProfessionsFrame, AuctionHouseFrame, MacroFrame, CommunitiesFrame, CalendarFrame, LegacySystemFrame (not every one is used by Camelot).
- **Vignettes:** `C_VignetteInfo.GetVignettePosition(vignetteGUID, uiMapID)` gives a marker's map position (a vector, `:GetXY()`); `info.vignetteGUID` is in `GetVignetteInfo`.
- Some legacy globals exist only as deprecation shims (`DoEmote`, `IsSpellKnown`, `GetSpellInfo`...). Prefer the `C_` namespaced versions (`C_ChatInfo.PerformEmote`, `C_SpellBook.*`, `C_Spell.*`).

## Showing combat values (checked against the 1.60.1.71037 API docs)

| Need | Use | Why it works with secrets |
|---|---|---|
| Health/power bar | `bar:SetMinMaxValues(0, UnitHealthMax(u))`, `bar:SetValue(UnitHealth(u))` | `SetMinMaxValues`/`SetValue` accept secret arguments from addons |
| Health number text | `AbbreviateLargeNumbers(UnitHealth(u))` into `SetText`/`SetFormattedText` | both accept secrets; returns a secret string |
| Health percent | `UnitHealthPercent(u, false, CurveConstants.ScaleTo100)` | percent 0-100 without addon maths |
| Cast bar with secret times | `bar:SetMinMaxValues(startMS, endMS)` then `bar:SetValue(GetTime() * 1000)` each frame | bar does the maths; countdown text can't be shown |
| Anything you branch on | `StzxUI.Plain(v)` first | testing a secret raises an error |

| Aura list | `C_UnitAuras.GetUnitAuras(unit, "HARMFUL|PLAYER", max, Enum.UnitAuraSortRule.Expiration)` | the game filters; the list's contents may be secret |
| Aura icon | `texture:SetTexture(aura.icon)` | `SetTexture` accepts secrets |
| Aura swipe | plain: `cooldown:SetCooldown(exp - dur, dur)`; secret: `cooldown:SetCooldownFromDurationObject(C_UnitAuras.GetAuraDuration(unit, aura.auraInstanceID))` (in `pcall`) | duration object, no addon maths |
| Aura stacks | `C_UnitAuras.GetAuraApplicationDisplayCount(unit, id, 2, 99)` into `SetText` | returns the game's own text |

## Combo points (Classic-style, on the target)

- Forever keeps combo points on the target: `GetComboPoints("player", "target")` (Blizzard's `Camelot/ComboFrame.lua` and `TargetBoundComboPointBar.lua`). Max from `UnitPowerMax("player", Enum.PowerType.ComboPoints)`, capped at 5.
- Events: `UNIT_POWER_UPDATE` / `UNIT_POWER_FREQUENT` for "player" with powerType "COMBO_POINTS", `PLAYER_TARGET_CHANGED`, `COMBO_TARGET_CHANGED` (points moved to a new target, count unchanged, no power event), `UNIT_MAXPOWER`.
- Druids: only while their power type is energy (cat form), Blizzard's `DruidComboPointBarMixin:ShouldShowComboPointBar`. Watch `UPDATE_SHAPESHIFT_FORM` / `UNIT_DISPLAYPOWER`.
- `GetComboPoints` and `UnitPower` are `SecretWhenUnitPowerRestricted`: StzxUI never compares the count. Each pip is a StatusBar with min i-1, max i, and every pip gets `SetValue(count)`.
- Blizzard's own pips sit on its target frame's portrait, so they vanish with it when StzxUI hides Blizzard's target frame.

## Aura rows the game fills in (aura containers, Forever 1.60.1 / patch 12.1)

In a fight the game refuses addons `GetUnitAuras` outright, even for your own target. Blizzard's answer is the aura container (`Interface/AddOns/Blizzard_AuraContainer` in the `forever` branch of wow-ui-source): the addon sets it up, the game fills it. StzxUI uses it for nameplates (`StzxUI_Nameplates/Containers.lua`), the player / target / focus / small frames (`StzxUI_UnitFrames/Auras.lua`) and party / raid debuffs (`StzxUI_UnitFrames/Group.lua`); the shared pieces (check, create, dress, resize after fights) are in `StzxUI/AuraRows.lua`.

- Make one: `CreateFrame("AuraContainer", nil, parent, "CustomAuraContainerTemplate")`. Check first with `C_XMLUtil.GetTemplateInfo("CustomAuraContainerTemplate")`.
- `container:SetUnit(unit)`, `container:SetEnabled(bool)` (off = no events), `container:UpdateAllAuras()`.
- Groups: `container:AddAuraGroup(key, filterString, { maxFrameCount, initializeFrame, candidateFilters, sortMethod, sortDirection, layout = { elementSpacing, groupSpacing, layoutIndex, ... } })`; later `SetAuraGroupFilterString / SetAuraGroupMaxFrameCount / SetAuraGroupEnabled(key, ...)`. One-aura slots (for a glow or a "big defensive" icon): `AddAuraSlot(key, filterString, options)`, anchored by hand.
- Filter words (`AuraUtil.AuraFilters`): HELPFUL, HARMFUL, PLAYER, RAID, CANCELABLE, INCLUDE_NAME_PLATE_ONLY, EXTERNAL_DEFENSIVE, CROWD_CONTROL, RAID_IN_COMBAT, RAID_PLAYER_DISPELLABLE, BIG_DEFENSIVE, IMPORTANT, DISPELLABLE. A leading `!` negates (not INCLUDE_NAME_PLATE_ONLY).
- `candidateFilters`: `includeSpellIDs` / `excludeSpellIDs` (only matched for buffs on friendly units and debuffs on enemies), `includeDispelTypes`, `maxDuration`, booleans such as `isFromPlayerOrPlayerPet`, `isStealable`, `nameplateShowPersonal`, `isBossAura`.
- Layout: the container sizes itself; `SetFlowLayoutAnchorPoint("BOTTOMLEFT")`, `SetFlowLayoutGrowthDirection(AnchorUtil.FlowDirection.Right, .Up)`, `SetFlowLayoutMaximumLineSize(n)`. Don't anchor other frames to a container (its size is secret).
- Buttons arrive blank, 10 per group up front. In `initializeFrame(button)` make your own textures, cooldown and font strings as children of the button and hand them over: `SetIcon(tex)`, `SetDurationCooldown(cd)`, `SetDurationText(fs)`, `SetApplicationCount(fs)`, `AddDispelTypeTexture(tex, { style = Enum.CustomAuraButtonDispelTypeTextureStyle.PreserveAsset, ... })` (PreserveAsset tints your texture by debuff type).
- After `initializeFrame` the game locks tainted code out of the buttons while auras are secret (`DenyTaintedAccessWhenAurasAreSecret`): resize or restyle them only out of combat.
- Buttons bring Blizzard's own tooltip on hover (`AuraButtonPrivateMixin:ShowTooltip`; the button must take the mouse) and can cancel the aura on a click, done by the game: `button:SetCancelAuraButtons("RightButtonUp")` (comma list of click tokens). Also `SetTooltipAnchorPoint("ANCHOR_...")`, `SetHideTooltipInCombat(bool)`.
- A container listens to `UNIT_AURA` for its unit, but not to the unit token changing meaning ("target" is someone new, "party1" after a roster change): call `UpdateAllAuras()` then (Blizzard's own comment says so). Tokens without aura events (`targettarget`) need it on a timer.
- Group layout options: `elementSpacing`, `lineSpacing`, `groupSpacing`, `groupLineSpacing`, `forceNewLine` (start the group on a new line), `elementWidth/Height`, `layoutIndex`; change later with `SetAuraGroupLayout(key, layout)`.

`UnitHealth` and `UnitHealthPercent` are marked `SecretReturns`; `UnitHealthMax`, `UnitPower`, `UnitCastingInfo` turn secret only in restricted situations. `StatusBar:SetTimerDuration` does **not** accept secret arguments from addons.

## Marker wheel: marking in fights from a held key

- `SetRaidTarget` is protected, so marking goes through Blizzard's `SECURE_ACTIONS.raidtarget` (attributes `marker`, `action` = toggle/set/set-unmarked/clear/clear-all, `unit`). StzxUI uses "set" so a slice never takes a marker off by accident.
- The key is an override binding (`SetOverrideBindingClick`) to a named secure button registered for "AnyDown","AnyUp". A `SecureHandlerWrapScript` pre-body on its OnClick gets `down`: key down puts the wheel at the mouse (`SetPoint("CENTER", "$cursor", ...)`, allowed in restricted code) and shows it; key up checks each slice's `IsUnderMouse()` and copies that slice's attributes onto the button, which then does the marking itself (`useOnKeyDown` false, so it acts on the up).
- Not proven in game yet: that IsUnderMouse on a frame handle answers during the key-up, and that the opener's own click runs after the pre-body changed its `type`.

## Forever-specific quirks found in other addons' notes

- **Names have surnames.** `UnitName(unit)` returns `first, surname` on Forever (a realm elsewhere). Whisper targets are the full two-word name.
- **Macro unit conditionals** like `[@player]` / `[@unit]` don't resolve on Forever.
- **Aura source** (`aura.sourceUnit`) can be nil even when the caster is visible; code defensively.
- **Quest events** pass a single quest ID (modern style), not index + ID.
- **Professions** come from `C_SkillInfo`; the old global skill-line API is gone. Match professions by skill line ID, not name.
- **Ace3** (latest release r1390, Feb 2026) doesn't list Forever. Questie ships a small `SetDesaturation` shim for AceGUI on Forever. StzxUI uses Blizzard's own `Settings` API for options instead, so it doesn't need AceGUI.
- **World map libraries:** HereBeDragons v34 recognizes Forever. Krowi's world-map-buttons library needs a fix on Forever (Questie patches its `HasNoOverlay` flag).
- **Settings with "shown" predicates** got one addon tainted through Blizzard's options search. Keep option pages simple.
- **CVars persist** in `WTF/Config.wtf`. An addon that changes a CVar must restore it when turned off.

## Public APIs other addons offer (integration instead of rebuilding)

| Addon | API | Use for StzxUI |
|---|---|---|
| Questie | `Questie.API` (`RegisterOnReady`, `RegisterForQuestUpdates`, `GetQuestObjectiveIconForUnit`) | Quest markers on StzxUI nameplates/frames |
| OpenMap | `OpenMapAPI` (`RegisterMenuToggle`, `RegisterDungeonSection`, `ShowWorld`, `WorldFromMap`, callbacks) | Add StzxUI layers/toggles to the map instead of owning it |
| DaylightUI | `DaylightUI.API` (documented in its `API.md`) | Only if StzxUI ever plugs into DaylightUI; not planned |

## Reference sources

- Blizzard UI source: https://github.com/Gethe/wow-ui-source (branch `forever`)
- API dumps, CVars, GlobalStrings: https://github.com/Ketho/BlizzardInterfaceResources (branch `forever`)
- Forever API change notes: https://warcraft.wiki.gg/wiki/Patch_1.60.1/API_changes
- Secret values explained: https://warcraft.wiki.gg/wiki/Patch_12.0.0/API_changes
- Game data tables per build: https://wago.tools (DB2 tables; Forever builds 1.60.1.x)
- Forever item/quest data: Wowhead's Forever database; ForeverDB.app
