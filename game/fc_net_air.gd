extends GSSimFcAirWire
## The weather, wind and disasters on the wire, held by `fc_net_knives.gd` as `fc_net_vehicles.gd` is.
##
## Weather goes out when it changes and to each player who joins; it carries its age, so a late joiner is in the same
## gust under the same snow. A disaster message is the addon's own dictionary.

const FcEvents := preload("fc_events.gd")
const FcKnifeEvents := preload("fc_knife_events.gd")
const DISASTER_BYTES := 4096

var bridge = null

var _hooked := false
