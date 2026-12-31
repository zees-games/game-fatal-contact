extends GSSimFcHostWire
## The wire between a solo client and the server process it owns (docs/sim-thread.md): one console
## line up as Ask.HOST, its answer down as the HOST sub-kind of the MORE event.

const FcKnifeEvents := preload("fc_knife_events.gd")
const TEXT_BYTES := 256
## A reply fills most of one datagram: the console's names in short lines were 300 packets at once to a client still in its join's long frame,
## three times what its socket holds.
const REPLY_BYTES := 2000
const REPLY_CHARS := REPLY_BYTES / 2
const SEQ_BITS := 8
