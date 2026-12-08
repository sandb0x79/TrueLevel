#!/usr/bin/env lua
-- Offline test runner (Lua 5.1). No busted required.
-- Usage from the addon root: lua tests/run.lua

local root = arg[0]:match("(.+)[/\\]tests[/\\]run%.lua$") or "."
_G.TrueLevelRoot = root

dofile(root .. "/tests/loader.lua")

local harness = dofile(root .. "/tests/harness.lua")
local fixture = dofile(root .. "/tests/fixture.lua")
local wowapi = dofile(root .. "/tests/wow_api.lua")

arg.harness = harness
arg.fixture = fixture
arg.wowapi = wowapi

dofile(root .. "/tests/engine_spec.lua")
dofile(root .. "/tests/resync_spec.lua")
dofile(root .. "/tests/guide_spec.lua")
dofile(root .. "/tests/snapshot_spec.lua")
dofile(root .. "/tests/bracket_spec.lua")
dofile(root .. "/tests/display_spec.lua")
dofile(root .. "/tests/arrow_spec.lua")
dofile(root .. "/tests/inarea_arrow_spec.lua")
dofile(root .. "/tests/corpse_arrow_spec.lua")
dofile(root .. "/tests/arrival_spec.lua")
dofile(root .. "/tests/planner_spec.lua")
dofile(root .. "/tests/planner_route_spec.lua")
dofile(root .. "/tests/availability_spec.lua")
dofile(root .. "/tests/automate_spec.lua")
dofile(root .. "/tests/chain_spec.lua")
dofile(root .. "/tests/questdb_spec.lua")
dofile(root .. "/tests/planner_db_spec.lua")
dofile(root .. "/tests/recorder_spec.lua")
dofile(root .. "/tests/ingest_spec.lua")
dofile(root .. "/tests/provenance_spec.lua")
dofile(root .. "/tests/areas_spec.lua")
dofile(root .. "/tests/level_fit_spec.lua")
dofile(root .. "/tests/mob_level_spec.lua")
dofile(root .. "/tests/orcreport_spec.lua")
dofile(root .. "/tests/inzone_spec.lua")
dofile(root .. "/tests/avail_spec.lua")
dofile(root .. "/tests/crafted_spec.lua")
dofile(root .. "/tests/review_079_spec.lua")
dofile(root .. "/tests/hold_detour_spec.lua")
dofile(root .. "/tests/travel_spec.lua")
dofile(root .. "/tests/compat_api_spec.lua")
dofile(root .. "/tests/travel_trainer_spec.lua")
dofile(root .. "/tests/crowd_spec.lua")
dofile(root .. "/tests/party_spec.lua")
dofile(root .. "/tests/clarity_spec.lua")
dofile(root .. "/tests/skip_undo_spec.lua")
dofile(root .. "/tests/flight_spec.lua")
dofile(root .. "/tests/standalone_spec.lua")
dofile(root .. "/tests/timer_spec.lua")
dofile(root .. "/tests/mount_spec.lua")
dofile(root .. "/tests/arrow_combat_spec.lua")
dofile(root .. "/tests/stats_spec.lua")
dofile(root .. "/tests/blocked_spec.lua")
dofile(root .. "/tests/restricted_events_spec.lua")
dofile(root .. "/tests/vendor_spec.lua")
dofile(root .. "/tests/greeting_spec.lua")
dofile(root .. "/tests/class_spec.lua")
dofile(root .. "/tests/targeting_spec.lua")
dofile(root .. "/tests/guide_ids_spec.lua")
dofile(root .. "/tests/replan_perf_spec.lua")
dofile(root .. "/tests/replan_perf2_spec.lua")
dofile(root .. "/tests/replan_slice_spec.lua")
dofile(root .. "/tests/perf_command_spec.lua")
dofile(root .. "/tests/cleanup_spec.lua")
dofile(root .. "/tests/package_spec.lua")

harness.summary()
