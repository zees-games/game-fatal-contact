extends RefCounted
## The bots' begin pass is gs-sim's (GSSimFcBotTick, asked by fc_bot_threads.gd): the bot table says who thinks and works
## the coasting bots' views, commands and recoil turns, and the roster sets the thinking bots up.

## Thinking bots whose brain steps gs-sim's plan named since start (the suites read it to know the plan ran).
static var planned := 0
