extends Node
## Screen stack for the tactical main menu.
##
##   MAIN_MENU  ->  LOBBY  ->  MAP_SELECT / MODE_SELECT   (lobby overlays)
##                        ->  LOADOUT                     (gunsmith / kit bench)
##                        ->  NETWORK                     (host / join page)
##
## Only the top screen is interactive. Escape or right-click pops one level.
## The root ARMORY menu is hidden whenever anything sits above it, so it can
## never show beside the lobby.

signal screen_changed(screen: int)

enum Screen { MAIN_MENU, LOBBY, MAP_SELECT, MODE_SELECT, LOADOUT, NETWORK }

const ROOT_FADE := 0.22

var menu: Control          # MainMenu.gd
var lobby: Control         # MultiplayerLobby.gd
var stack: Array[int] = [Screen.MAIN_MENU]
var _busy := false


func setup(owner_menu: Control, lobby_node: Control) -> void:
	menu = owner_menu
	lobby = lobby_node


func current() -> int:
	return stack[stack.size() - 1]


func depth() -> int:
	return stack.size()


func push(screen: int, instant: bool = false) -> void:
	if _busy or screen == current():
		return
	var from: int = current()
	stack.append(screen)
	_enter(screen, from, instant)
	screen_changed.emit(screen)


func back() -> void:
	if _busy or stack.size() <= 1:
		return
	var leaving: int = stack.pop_back()
	_leave(leaving, current())
	screen_changed.emit(current())


## Pop everything above the root (used when a match launches or the scene resets).
func reset_to_root() -> void:
	while stack.size() > 1:
		back()


func _enter(screen: int, from: int, instant: bool) -> void:
	match screen:
		Screen.LOBBY:
			if from == Screen.MAIN_MENU:
				menu.call("set_root_menu_visible", false, instant)
			menu.call("enter_lobby_view", instant)
			lobby.call("open", instant)
		Screen.MAP_SELECT:
			lobby.call("open_map_overlay")
		Screen.MODE_SELECT:
			lobby.call("open_mode_overlay")
		Screen.LOADOUT:
			lobby.call("hide_for_subscreen")
			menu.call("lobby_open_loadout")
		Screen.NETWORK:
			lobby.call("hide_for_subscreen")
			menu.call("lobby_open_network")


func _leave(screen: int, to: int) -> void:
	match screen:
		Screen.LOBBY:
			lobby.call("close")
			menu.call("exit_lobby_view")
			if to == Screen.MAIN_MENU:
				menu.call("set_root_menu_visible", true, false)
		Screen.MAP_SELECT:
			lobby.call("close_map_overlay")
		Screen.MODE_SELECT:
			lobby.call("close_mode_overlay")
		Screen.LOADOUT:
			menu.call("lobby_close_subscreen")
			menu.call("enter_lobby_view", false)
			lobby.call("show_from_subscreen")
		Screen.NETWORK:
			menu.call("lobby_close_subscreen")
			menu.call("enter_lobby_view", false)
			lobby.call("show_from_subscreen")


## Escape / right-click. Returns true when the router consumed it.
func handle_back_input(event: InputEvent) -> bool:
	if stack.size() <= 1:
		return false
	var is_back: bool = event.is_action_pressed("ui_cancel")
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		# The gunsmith uses the right mouse button for orbiting the weapon.
		if mb.button_index == MOUSE_BUTTON_RIGHT and mb.pressed and current() != Screen.LOADOUT:
			is_back = true
	if not is_back:
		return false
	back()
	return true
