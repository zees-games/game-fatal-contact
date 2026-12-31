extends "fc_net_toys.gd"
## Glass panes of a converted map: the server decides when one breaks and tells every client, which only follows.

## Panes only change with a map, so a tick costs O(1) reads: the group's size and the count a
## map change raises. The pane scan itself runs only when either moved.
var _panes_seen := -1
## Raised by every map change, handled up to [member _panes_done]; gs-sim watches it.
var _panes_epoch := 1
var _panes_done := 0
var _panes_game_hooked: Object = null
