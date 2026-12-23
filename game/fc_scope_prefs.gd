extends "res://addons/gs_weapon/view/gs_weapon_scope_prefs.gd"

## The player's scope settings (cl_scope_mode, cl_scope_walk_clear): gs-weapon's shared prefs under an
## Fatal Contact name, so the player script reads them without depending on the view arms (which depend on the player).


## Every build, web included, starts in the lens view (the base's mode 1): a normal screen with the rifle drawn and the zoom in its own scope.
## `cl_scope_mode` picks 1 or 2; a server scope_mode rule can pin one.
