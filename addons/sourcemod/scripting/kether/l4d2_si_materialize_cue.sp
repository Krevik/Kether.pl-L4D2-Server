/*
 * L4D2 SI Materialize Cue (Kether)
 *
 * Exactly one audible spawn sound per materialize, delivered reliably.
 *
 * What the game does (server_srv.so): a ghost that materializes gets no spawn sound for the
 * survivors. The class "Alert" vocal and the survivors' spawn music only play in
 * CTerrorPlayer::Spawn for non-ghost spawns (bots, tank). After materializing, the first
 * UpdateZombieSounds call usually plays the class idle vocal (*_lurk_*, 85 dB, CHAN_VOICE),
 * depending on the SI's class state; hunters get nothing. A jockey is the exception: its laugh comes
 * from CTerrorPlayer::UpdateLeap (JockeyZombie.Recognize, 105 dB), on the first tick after it
 * materializes, because MaterializeFromGhost does not touch the vocalize timer.
 * Every sound, the game's and SourceMod's alike, is sent unreliably: it rides in one snapshot
 * and is gone if that packet is lost.
 *
 * What this plugin does, per materialize (hunters never, they spawn silently on purpose):
 *  - the game's own spawn-time vocal is caught, blocked and re-emitted (same entity, channel, level,
 *    pitch) through te_reliable_sound, so it can't be lost; nothing is added, the spawn is heard once.
 *    The game only sends it to players whose PAS contains the spawn point and who are within
 *    2000 / attenuation units (CPASAttenuationFilter), so a spawn behind walls in another part of
 *    the map may reach nobody. With sm_si_materialize_cue_relay_everyone 1 it goes to every player,
 *    like the plugin's own cue; distance still makes it quieter on the client.
 *    sm_si_materialize_cue_relay_level evens out the classes the game left quiet (Boomer 85 dB
 *    against Jockey 105) and sm_si_materialize_cue_relay_channel moves the vocal off CHAN_VOICE,
 *    where the SI's next vocal would cut it short. Mix groups are matched by sample path
 *    (player/jockey/... is PZJockey in scripts/soundmixers.txt), so a mix layer that ducks the SI
 *    groups, such as the adrenaline layer, still applies: the level is what compensates for it.
 *  - classes in sm_si_materialize_cue_own_classes (all by default) don't use the game's vocal: the
 *    plugin's own class cue goes out on the frame after materializing, and the game's idle vocals are
 *    dropped for sm_si_materialize_cue_guard seconds so the spawn isn't heard twice. The guard is short
 *    on purpose: in a week of logs a 1.5 s guard removed the charger's SpotPrey roar (0.3-1.3 s after
 *    the spawn) in a third of its spawns, often leaving a half-second grunt as the only sound.
 *  - the other classes: if the game stays silent for sm_si_materialize_cue_delay seconds, the plugin
 *    plays its own class cue instead, with the same guard.
 *  - the own cue goes out on CHAN_STATIC. The client (engine.dll, SND_PickDynamicChannel) has 64
 *    dynamic channels; when they are full it replaces a playing sound that isn't on CHAN_VOICE or
 *    CHAN_STREAM, and CHAN_AUTO is fair game. It also throws away a dynamic sound that is inaudible in
 *    its first instant. CHAN_STATIC sounds use a separate pool, are never replaced, skip that check,
 *    and still follow the SI. They don't cut the SI's CHAN_VOICE vocals either.
 *  - the own cue is verified: the sound hook has to see te_reliable_sound emit it, otherwise it is
 *    played with EmitSoundToAll. The log shows the recipients the engine really got.
 *  - boomer: MaterializeFromGhost itself starts BoomerZombie.Gurgle, a loop on CHAN_VOICE. With the own
 *    cue it is left alone: it plays next to the cue and keeps the boomer audible until its next vocal.
 *    With a relayed groan it is dropped, because the groan replaces it on that channel in the same tick
 *    and the relay arrives one tick later.
 *  - a relay is dropped if the SI died, respawned or became a ghost again before it went out.
 * Without te_reliable_sound (Tickrate Enabler missing/old) the game's vocal is left alone and the
 * cue falls back to EmitSoundToAll (unreliable).
 */

#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <sdktools>
#include <left4dhooks>

#define PLUGIN_VERSION "2.5.0"

#define TEAM_SURVIVOR 2
#define TEAM_INFECTED 3
#define SPAWN_CUE_COOLDOWN 2.5
#define RELIABLE_SOUND_COMMAND "te_reliable_sound"
#define MIN_VANILLA_WAIT 0.05
#define MATERIALIZE_WINDOW 0.1	// Pre forward -> gurgle: same usercmd, so effectively the same instant

#define ZC_SMOKER  1
#define ZC_BOOMER  2
#define ZC_HUNTER  3
#define ZC_SPITTER 4
#define ZC_JOCKEY  5
#define ZC_CHARGER 6
#define ZC_TANK    8

#define CUE_SMOKER  (1 << 0)
#define CUE_BOOMER  (1 << 1)
#define CUE_HUNTER  (1 << 2)
#define CUE_SPITTER (1 << 3)
#define CUE_JOCKEY  (1 << 4)
#define CUE_CHARGER (1 << 5)
#define CUE_TANK    (1 << 6)

ConVar g_CvarEnable;
ConVar g_CvarChannel;
ConVar g_CvarLevel;
ConVar g_CvarClasses;
ConVar g_CvarDelay;
ConVar g_CvarReliable;
ConVar g_CvarSource;
ConVar g_CvarGuard;
ConVar g_CvarRelayEveryone;
ConVar g_CvarRelayLevel;
ConVar g_CvarRelayChannel;
ConVar g_CvarOwnClasses;
ConVar g_CvarDebug;

bool g_bWaitingForVanilla[MAXPLAYERS + 1];	// spawn decision still open
bool g_bOwnCueIsSpawnSound[MAXPLAYERS + 1];	// our cue is the spawn sound: drop the game's idle vocals during the guard
bool g_bMaterializing[MAXPLAYERS + 1];		// boomer inside MaterializeFromGhost: drop its gurgle
int g_iSpawnSerial[MAXPLAYERS + 1];			// invalidates timers and relays of an older spawn
float g_flMaterializedAt[MAXPLAYERS + 1];
float g_flMaterializingAt[MAXPLAYERS + 1];
float g_flLastSpawnCueAt[MAXPLAYERS + 1];

// The own cue being emitted right now: lets the sound hook recognize it and confirm it went out.
bool g_bEmittingCue;
bool g_bCueSeen;
int g_iCueRecipients;
char g_sEmittingCue[PLATFORM_MAX_PATH];

char g_sLogPath[PLATFORM_MAX_PATH];

// Cue samples: about a second or longer and loud from the start. Left out on purpose: charger_lurk_16
// (0.5 s) and _06, and the ones with a quiet first second: male_boomer_lurk_02/03/05, smoker_alert_01/02/03.

stock const char g_sJockeyCue[][] = {
	"player/jockey/voice/alert/jockey_02.wav",
	"player/jockey/voice/alert/jockey_04.wav",
	"player/jockey/voice/idle/jockey_spotprey_01.wav",
	"player/jockey/voice/idle/jockey_spotprey_02.wav",
};

stock const char g_sSpitterCue[][] = {
	"player/spitter/voice/alert/spitter_alert_01.wav",
	"player/spitter/voice/alert/spitter_alert_02.wav",
	"player/spitter/voice/idle/spitter_spotprey_03.wav",
	"player/spitter/voice/idle/spitter_spotprey_06.wav",
};

stock const char g_sBoomerCue[][] = {
	"player/boomer/voice/idle/male_boomer_lurk_01.wav",
	"player/boomer/voice/idle/male_boomer_lurk_04.wav",
	"player/boomer/voice/idle/male_boomer_lurk_06.wav",
	"player/boomer/voice/idle/male_boomer_lurk_12.wav",
	"player/boomer/voice/idle/male_boomer_lurk_13.wav",
	"player/boomer/voice/idle/male_boomer_lurk_14.wav",
};

stock const char g_sChargerCue[][] = {
	"player/charger/voice/alert/charger_alert_01.wav",
	"player/charger/voice/alert/charger_alert_02.wav",
	"player/charger/voice/idle/charger_spotprey_01.wav",
	"player/charger/voice/idle/charger_spotprey_02.wav",
	"player/charger/voice/idle/charger_spotprey_03.wav",
};

stock const char g_sSmokerCue[][] = {
	"player/smoker/voice/alert/smoker_alert_04.wav",
	"player/smoker/voice/alert/smoker_alert_05.wav",
	"player/smoker/voice/alert/smoker_alert_06.wav",
	"player/smoker/voice/idle/smoker_spotprey_09.wav",
	"player/smoker/voice/idle/smoker_spotprey_13.wav",
};

public Plugin myinfo = {
	name        = "L4D2 SI Materialize Cue",
	author      = "Kether.pl",
	description = "Exactly one reliable spawn sound per SI materialize (hunters stay silent).",
	version     = PLUGIN_VERSION,
	url         = "https://github.com/Krevik/Kether.pl-L4D2-Server",
};

public void OnPluginStart() {
	g_CvarEnable   = CreateConVar("sm_si_materialize_cue", "1",
		"Enable SI materialize spawn sounds (0=off, 1=on).", _, true, 0.0, true, 1.0);
	g_CvarChannel  = CreateConVar("sm_si_materialize_cue_channel", "6",
		"Sound channel of the plugin's own cue: 6=STATIC (recommended, the client never drops it for another sound), 0=AUTO, 2=VOICE.", _, true, 0.0, true, 7.0);
	g_CvarLevel    = CreateConVar("sm_si_materialize_cue_level", "110",
		"Sound level (dB) of the plugin's own cue. The game's vocals keep their own level.", _, true, 60.0, true, 120.0);
	g_CvarClasses  = CreateConVar("sm_si_materialize_cue_classes", "59",
		"Bitmask: 1=Smoker, 2=Boomer, 8=Spitter, 16=Jockey, 32=Charger (4=Hunter and 64=Tank are always ignored).", _, true, 0.0, true, 127.0);
	g_CvarDelay    = CreateConVar("sm_si_materialize_cue_delay", "0.18",
		"Seconds after materializing to wait for the game's own spawn vocal before playing the plugin's cue. Only for classes not in _own_classes; those get the cue on the next frame.", _, true, 0.0, true, 1.0);
	g_CvarReliable = CreateConVar("sm_si_materialize_cue_reliable", "1",
		"Send spawn sounds reliably through Tickrate Enabler's te_reliable_sound when it exists (0=never).", _, true, 0.0, true, 1.0);
	g_CvarSource   = CreateConVar("sm_si_materialize_cue_source", "0",
		"Source of the plugin's own cue: 0=the SI (moves with it), 1=the world at the SI's position.", _, true, 0.0, true, 1.0);
	g_CvarGuard    = CreateConVar("sm_si_materialize_cue_guard", "0.4",
		"With the plugin's own cue, drop the game's idle vocals for this many seconds after materializing (no double spawn sound). Keep it short: later vocals are what keeps the SI audible.", _, true, 0.0, true, 5.0);
	g_CvarRelayEveryone = CreateConVar("sm_si_materialize_cue_relay_everyone", "1",
		"Who gets the game's own spawn vocal: 0=only the players the game picked (PAS + range), 1=every player, like the plugin's own cue.", _, true, 0.0, true, 1.0);
	g_CvarRelayLevel = CreateConVar("sm_si_materialize_cue_relay_level", "105",
		"Sound level (dB) of the game's own spawn vocal: -1=keep the game's own (Jockey 105, Charger/Smoker 95, Boomer 85), 51-180=force this level. The level becomes attenuation 20/(dB-50), which gives a radius of 100*(dB-50) units: 3500 at 85 dB, 5500 at 105, 13000 at 180. 50 or less falls back to attenuation 4.0 (500 u), so it carries less, not more.", _, true, -1.0, true, 180.0);
	g_CvarRelayChannel = CreateConVar("sm_si_materialize_cue_relay_channel", "-1",
		"Sound channel of the game's own spawn vocal: -1=keep the game's own (VOICE, where the SI's next vocal cuts the spawn sound short), 0=AUTO, 6=STATIC.", _, true, -1.0, true, 7.0);
	g_CvarOwnClasses = CreateConVar("sm_si_materialize_cue_own_classes", "59",
		"Classes whose spawn-time vocal from the game is dropped so the plugin's own cue is the spawn sound: one known sample per class, at _level dB, on _channel, to every player. Same bitmask as _classes, 59=all of them by default, because what the game plays at a spawn is an ordinary idle line whose level, channel and timing differ per class and which can be missing entirely. 0=always prefer the game's own vocal (relayed).", _, true, 0.0, true, 127.0);
	g_CvarDebug   = CreateConVar("sm_si_materialize_cue_debug", "0",
		"Log every spawn sound decision to logs/l4d2_si_materialize_cue.log (0=off, 1=on).", _, true, 0.0, true, 1.0);

	CreateConVar("sm_si_materialize_cue_mode", "0", "Deprecated. Ignored since 1.4.", FCVAR_NOTIFY);

	BuildPath(Path_SM, g_sLogPath, sizeof(g_sLogPath), "logs/l4d2_si_materialize_cue.log");

	AddNormalSoundHook(SoundHook_SpawnVocal);
	HookEvent("player_death", Event_PlayerDeath);

	AutoExecConfig(true, "l4d2_si_materialize_cue", "sourcemod");
}

public void OnClientDisconnect(int client) {
	ResetClient(client);
}

public void OnMapStart() {
	PrecacheCueArray(g_sJockeyCue, sizeof(g_sJockeyCue));
	PrecacheCueArray(g_sSpitterCue, sizeof(g_sSpitterCue));
	PrecacheCueArray(g_sBoomerCue, sizeof(g_sBoomerCue));
	PrecacheCueArray(g_sChargerCue, sizeof(g_sChargerCue));
	PrecacheCueArray(g_sSmokerCue, sizeof(g_sSmokerCue));
}

void Event_PlayerDeath(Event event, const char[] name, bool dontBroadcast) {
	int client = GetClientOfUserId(event.GetInt("userid"));
	if (client > 0 && client <= MaxClients) {
		ResetClient(client);
	}
}

void ResetClient(int client) {
	g_bWaitingForVanilla[client] = false;
	g_bOwnCueIsSpawnSound[client] = false;
	g_bMaterializing[client] = false;
	g_iSpawnSerial[client]++;
	g_flLastSpawnCueAt[client] = 0.0;
}

// Back to ghost: the next materialize is a new spawn, whatever the cooldown says.
public void L4D_OnEnterGhostState(int client) {
	if (client >= 1 && client <= MaxClients) {
		ResetClient(client);
	}
}

// Arms the gurgle drop (relayed groan only, the own cue doesn't use the gurgle's channel): BoomerZombie.Gurgle is emitted inside MaterializeFromGhost, before the post forward.
public Action L4D_OnMaterializeFromGhostPre(int client) {
	if (client < 1 || client > MaxClients) {
		return Plugin_Continue;
	}
	g_bMaterializing[client] = g_CvarEnable.BoolValue && IsClientInGame(client)
		&& GetClientTeam(client) == TEAM_INFECTED
		&& GetEntProp(client, Prop_Send, "m_zombieClass") == ZC_BOOMER && IsClassEnabled(ZC_BOOMER)
		&& !IsOwnCueClass(ZC_BOOMER);
	g_flMaterializingAt[client] = GetGameTime();
	return Plugin_Continue;
}

// Another plugin blocked the materialize: the boomer stays a ghost, nothing to drop.
public void L4D_OnMaterializeFromGhost_PostHandled(int client) {
	if (client >= 1 && client <= MaxClients) {
		g_bMaterializing[client] = false;
	}
}

public void L4D_OnMaterializeFromGhost(int client) {
	if (client >= 1 && client <= MaxClients) {
		g_bMaterializing[client] = false;
	}
	if (!g_CvarEnable.BoolValue || client < 1 || client > MaxClients
		|| !IsClientInGame(client) || GetClientTeam(client) != TEAM_INFECTED) {
		return;
	}

	int zombieClass = GetEntProp(client, Prop_Send, "m_zombieClass");
	// Hunters spawn silently on purpose: nothing is added, relayed or blocked for them.
	if (zombieClass == ZC_HUNTER || !IsClassEnabled(zombieClass)) {
		return;
	}

	float now = GetGameTime();
	if (g_flLastSpawnCueAt[client] > 0.0 && now - g_flLastSpawnCueAt[client] < SPAWN_CUE_COOLDOWN) {
		LogDecision(client, "skipped (cooldown)", "-", -1);
		return;
	}

	g_iSpawnSerial[client]++;
	bool ownCue = IsOwnCueClass(zombieClass);
	g_bWaitingForVanilla[client] = !ownCue;
	g_bOwnCueIsSpawnSound[client] = ownCue;
	g_flMaterializedAt[client] = now;
	g_flLastSpawnCueAt[client] = now;

	if (ownCue) {
		// Nothing to wait for. Next frame, so the SI's new state is already on its way to the clients.
		DataPack framePack = new DataPack();
		framePack.WriteCell(GetClientUserId(client));
		framePack.WriteCell(g_iSpawnSerial[client]);
		RequestFrame(Frame_PlayOwnCue, framePack);
		return;
	}

	float delay = g_CvarDelay.FloatValue;
	if (delay < MIN_VANILLA_WAIT) {
		delay = MIN_VANILLA_WAIT; // the game vocalizes in PostThink right after materializing
	}

	DataPack pack;
	CreateDataTimer(delay, Timer_PlayOwnCue, pack, TIMER_FLAG_NO_MAPCHANGE);
	pack.WriteCell(GetClientUserId(client));
	pack.WriteCell(g_iSpawnSerial[client]);
}

bool IsClassEnabled(int zombieClass) {
	int mask = g_CvarClasses.IntValue;

	switch (zombieClass) {
		case ZC_SMOKER:  return (mask & CUE_SMOKER) != 0;
		case ZC_BOOMER:  return (mask & CUE_BOOMER) != 0;
		case ZC_SPITTER: return (mask & CUE_SPITTER) != 0;
		case ZC_JOCKEY:  return (mask & CUE_JOCKEY) != 0;
		case ZC_CHARGER: return (mask & CUE_CHARGER) != 0;
	}

	return false;
}

bool ReliableSoundAvailable() {
	return g_CvarReliable.BoolValue && CommandExists(RELIABLE_SOUND_COMMAND);
}

// Arguments te_reliable_sound accepts.
bool IsRelayable(int channel, int level, float volume, int pitch, int flags) {
	return channel >= 0 && channel <= 7
		&& level >= 0 && level <= 255
		&& volume >= 0.0 && volume <= 1.0
		&& pitch >= 1 && pitch <= 255
		&& flags >= 0;
}

// Sound level the relayed spawn vocal goes out at. The classes are not equally loud in the game
// (Jockey 105 dB, Charger/Smoker 95, Boomer 85), and with relay_everyone the client's own distance
// attenuation, not the server's filter, is what makes the quiet ones inaudible. CBaseEntity::EmitSound
// turns the level into attenuation 4.0 for 50 dB or less and 20/(dB-50) above that, and
// CPASAttenuationFilter sends the sound within 2000/attenuation units: 500 u up to 50 dB, then
// 100*(dB-50), i.e. 3500 u at 85 dB against 5500 u at 105 dB. A low level is therefore not a way to
// make the sound carry everywhere; it carries less.
int RelayLevel(int gameLevel) {
	int forced = g_CvarRelayLevel.IntValue;
	return forced < 0 ? gameLevel : forced;
}

// Channel the relayed spawn vocal goes out on. The game uses CHAN_VOICE, and a later sound on that
// same channel of the same SI (a pain sound, the next idle line, the forced laugh of
// l4d2_unsilent_jockey) replaces it, so the spawn sound can be cut off mid-sample. Another channel
// lets it play to the end, at the cost of overlapping with those sounds.
int RelayChannel(int gameChannel) {
	int forced = g_CvarRelayChannel.IntValue;
	return forced < 0 ? gameChannel : forced;
}

// Every player who should hear sounds: humans and SourceTV, not bots.
int FillEveryone(int clients[MAXPLAYERS]) {
	int count = 0;
	for (int i = 1; i <= MaxClients && count < MAXPLAYERS; i++) {
		if (IsClientInGame(i) && (!IsFakeClient(i) || IsClientSourceTV(i))) {
			clients[count++] = i;
		}
	}
	return count;
}

bool IsVoiceSample(const char[] sample) {
	return StrContains(sample, "/voice/", false) != -1;
}

// Classes where the plugin's own cue replaces the game's spawn-time vocal instead of relaying it.
bool IsOwnCueClass(int zombieClass) {
	int mask = g_CvarOwnClasses.IntValue;

	switch (zombieClass) {
		case ZC_SMOKER:  return (mask & CUE_SMOKER) != 0;
		case ZC_BOOMER:  return (mask & CUE_BOOMER) != 0;
		case ZC_SPITTER: return (mask & CUE_SPITTER) != 0;
		case ZC_JOCKEY:  return (mask & CUE_JOCKEY) != 0;
		case ZC_CHARGER: return (mask & CUE_CHARGER) != 0;
	}

	return false;
}

// The vocals the game uses as a spawn sound: the class idle line (the *_lurk_* lines, the jockey's
// Recognize laugh) and the Alert line. Pain, attack and death vocals are never a spawn sound, so they
// are left alone even while the spawn decision is still open.
bool IsSpawnVocal(const char[] sample) {
	return IsIdleVocal(sample) || StrContains(sample, "/voice/alert/", false) != -1;
}

bool IsIdleVocal(const char[] sample) {
	return StrContains(sample, "/voice/idle/", false) != -1
		|| StrContains(sample, "lurk", false) != -1
		|| StrContains(sample, "breath", false) != -1;
}

Action SoundHook_SpawnVocal(int clients[MAXPLAYERS], int &numClients, char sample[PLATFORM_MAX_PATH],
	int &entity, int &channel, float &volume, int &level, int &pitch, int &flags,
	char soundEntry[PLATFORM_MAX_PATH], int &seed)
{
	if (g_bEmittingCue && StrEqual(sample, g_sEmittingCue, false)) {
		g_bCueSeen = true;
		g_iCueRecipients = numClients;
		return Plugin_Continue;
	}
	if (entity < 1 || entity > MaxClients) {
		return Plugin_Continue;
	}
	if (!g_bWaitingForVanilla[entity] && !g_bOwnCueIsSpawnSound[entity] && !g_bMaterializing[entity]) {
		return Plugin_Continue;
	}
	if (!IsClientInGame(entity) || GetClientTeam(entity) != TEAM_INFECTED || !IsVoiceSample(sample)) {
		return Plugin_Continue;
	}

	if (g_bMaterializing[entity] && StrContains(sample, "indigestion", false) != -1) {
		// BoomerZombie.Gurgle from MaterializeFromGhost. Vanilla replaces it with the groan in the same
		// snapshot; the groan is relayed a tick later, so drop the gurgle (it is not the spawn decision).
		// Without te_reliable_sound nothing is relayed and the game's sounds are left alone.
		g_bMaterializing[entity] = false;
		if (GetGameTime() - g_flMaterializingAt[entity] <= MATERIALIZE_WINDOW && ReliableSoundAvailable()) {
			LogDecision(entity, "dropped materialize gurgle", sample, numClients);
			return Plugin_Stop;
		}
		return Plugin_Continue;
	}

	if (g_bWaitingForVanilla[entity]) {
		// A pain / attack / death vocal is not the spawn sound: leave it alone, keep waiting.
		if (!IsSpawnVocal(sample)) {
			return Plugin_Continue;
		}

		// The game's own spawn-time vocal: this is the spawn sound, nothing else will be added.
		g_bWaitingForVanilla[entity] = false;
		bool everyone = g_CvarRelayEveryone.BoolValue;
		int outLevel = RelayLevel(level);
		int outChannel = RelayChannel(channel);

		// numClients in the log is always the game's own pick, so PAS / range cuts stay visible.
		if ((everyone || numClients > 0) && ReliableSoundAvailable() && IsRelayable(outChannel, outLevel, volume, pitch, flags)) {
			DataPack pack = new DataPack();
			pack.WriteCell(GetClientUserId(entity));
			pack.WriteCell(g_iSpawnSerial[entity]);
			pack.WriteCell(outChannel);
			pack.WriteCell(outLevel);
			pack.WriteFloat(volume);
			pack.WriteCell(pitch);
			pack.WriteCell(flags);
			pack.WriteString(sample);
			pack.WriteCell(everyone);
			pack.WriteCell(numClients);
			for (int i = 0; i < numClients; i++) {
				pack.WriteCell(clients[i]);
			}
			// Re-emit on the next frame, outside of SourceMod's sound hook.
			RequestFrame(Frame_RelayReliably, pack);
			LogDecision(entity, everyone ? "relay (reliable, to everyone)" : "relay (reliable)", sample, numClients);
			return Plugin_Stop;
		}

		if (everyone) {
			// No te_reliable_sound: still send it to every player, the normal (unreliable) way.
			LogDecision(entity, "vanilla to everyone (unreliable)", sample, numClients);
			numClients = FillEveryone(clients);
			level = outLevel;
			channel = outChannel;
			return Plugin_Changed;
		}

		if (outLevel != level || outChannel != channel) {
			LogDecision(entity, "vanilla (unreliable, level/channel forced)", sample, numClients);
			level = outLevel;
			channel = outChannel;
			return Plugin_Changed;
		}

		LogDecision(entity, "vanilla (unreliable)", sample, numClients);
		return Plugin_Continue;
	}

	if (!g_bOwnCueIsSpawnSound[entity]) {
		return Plugin_Continue;
	}

	// Our own cue is the spawn sound: drop the game's idle vocals for a moment so the spawn isn't heard
	// twice. Pain / attack / death vocals and the boomer's gurgle loop always pass.
	if (GetGameTime() - g_flMaterializedAt[entity] > g_CvarGuard.FloatValue) {
		g_bOwnCueIsSpawnSound[entity] = false;
		return Plugin_Continue;
	}
	if (IsSpawnVocal(sample) && StrContains(sample, "indigestion", false) == -1) {
		LogDecision(entity, "dropped game vocal (guard)", sample, numClients);
		return Plugin_Stop;
	}
	return Plugin_Continue;
}

void Frame_RelayReliably(any data) {
	DataPack pack = view_as<DataPack>(data);
	pack.Reset();
	int client = GetClientOfUserId(pack.ReadCell());
	int serial = pack.ReadCell();
	int channel = pack.ReadCell();
	int level = pack.ReadCell();
	float volume = pack.ReadFloat();
	int pitch = pack.ReadCell();
	int flags = pack.ReadCell();
	char sample[PLATFORM_MAX_PATH];
	pack.ReadString(sample, sizeof(sample));
	bool everyone = pack.ReadCell();
	int numClients = pack.ReadCell();
	int recipients[MAXPLAYERS];
	int count = 0;
	for (int i = 0; i < numClients; i++) {
		int recipient = pack.ReadCell();
		if (recipient >= 1 && recipient <= MaxClients && IsClientInGame(recipient) && count < MAXPLAYERS) {
			recipients[count++] = recipient;
		}
	}
	delete pack;

	// Same spawn, still a live, materialized SI: otherwise the vocal would play after its death or respawn.
	if (client < 1 || serial != g_iSpawnSerial[client] || (!everyone && count == 0) || !IsClientInGame(client)
		|| !IsPlayerAlive(client) || GetClientTeam(client) != TEAM_INFECTED || GetEntProp(client, Prop_Send, "m_isGhost")) {
		return;
	}

	if (ReliableSoundAvailable()) {
		if (everyone) {
			// No client list: every human player and SourceTV.
			ServerCommand("%s %d %d %d %.3f %d %d - \"%s\"", RELIABLE_SOUND_COMMAND,
				client, channel, level, volume, pitch, flags, sample);
		} else {
			char list[256];
			for (int i = 0; i < count; i++) {
				Format(list, sizeof(list), "%s%s%d", list, i > 0 ? "," : "", recipients[i]);
			}
			ServerCommand("%s %d %d %d %.3f %d %d - \"%s\" %s", RELIABLE_SOUND_COMMAND,
				client, channel, level, volume, pitch, flags, sample, list);
		}
		ServerExecute();
	} else if (everyone) {
		EmitSoundToAll(sample, client, channel, level, flags, volume, pitch);
	} else {
		// te_reliable_sound went away in the meantime: play it the normal way rather than lose it.
		EmitSound(recipients, count, sample, client, channel, level, flags, volume, pitch);
	}
}

Action Timer_PlayOwnCue(Handle timer, DataPack pack) {
	pack.Reset();
	int client = GetClientOfUserId(pack.ReadCell());
	int serial = pack.ReadCell();

	if (client < 1 || serial != g_iSpawnSerial[client] || !g_bWaitingForVanilla[client]) {
		return Plugin_Stop; // the game vocalized (relayed), or a newer spawn / death happened
	}
	g_bWaitingForVanilla[client] = false;
	g_bOwnCueIsSpawnSound[client] = true;
	PlayOwnCue(client);
	return Plugin_Stop;
}

void Frame_PlayOwnCue(any data) {
	DataPack pack = view_as<DataPack>(data);
	pack.Reset();
	int client = GetClientOfUserId(pack.ReadCell());
	int serial = pack.ReadCell();
	delete pack;

	if (client > 0 && serial == g_iSpawnSerial[client]) {
		PlayOwnCue(client);
	}
}

void PlayOwnCue(int client) {
	if (!IsClientInGame(client)) {
		return;
	}
	if (!IsPlayerAlive(client) || GetClientTeam(client) != TEAM_INFECTED || GetEntProp(client, Prop_Send, "m_isGhost")) {
		LogDecision(client, "skipped (dead, ghost or not infected)", "-", -1);
		return;
	}

	char sound[PLATFORM_MAX_PATH];
	if (!PickCueSound(GetEntProp(client, Prop_Send, "m_zombieClass"), sound, sizeof(sound))) {
		LogDecision(client, "skipped (no cue for this class)", "-", -1);
		return;
	}

	int channel = g_CvarChannel.IntValue;
	int level = g_CvarLevel.IntValue;
	float origin[3];
	GetClientAbsOrigin(client, origin);
	bool fromWorld = g_CvarSource.IntValue == 1;
	bool reliable = ReliableSoundAvailable();

	strcopy(g_sEmittingCue, sizeof(g_sEmittingCue), sound);
	g_bCueSeen = false;
	g_iCueRecipients = 0;
	g_bEmittingCue = true;

	if (reliable) {
		if (fromWorld) {
			ServerCommand("%s 0 %d %d 1.0 100 0 %.1f,%.1f,%.1f \"%s\"", RELIABLE_SOUND_COMMAND,
				channel, level, origin[0], origin[1], origin[2], sound);
		} else {
			ServerCommand("%s %d %d %d 1.0 100 0 - \"%s\"", RELIABLE_SOUND_COMMAND, client, channel, level, sound);
		}
		ServerExecute();
	}

	bool sentReliably = g_bCueSeen;
	if (!sentReliably) {
		// No te_reliable_sound, or it refused (it only prints a warning to the server console).
		EmitSoundToAll(sound, fromWorld ? SOUND_FROM_WORLD : client, channel, level, SND_NOFLAGS, 1.0, 100, -1, origin);
	}
	g_bEmittingCue = false;

	if (sentReliably) {
		LogDecision(client, fromWorld ? "own cue (reliable, world)" : "own cue (reliable)", sound, g_iCueRecipients);
	} else if (!g_bCueSeen) {
		LogDecision(client, "own cue FAILED (no emit seen)", sound, 0);
	} else {
		LogDecision(client, reliable ? "own cue (unreliable, te_reliable_sound failed)" : "own cue (unreliable)", sound, g_iCueRecipients);
	}
}

void LogDecision(int client, const char[] decision, const char[] sample, int numClients) {
	if (!g_CvarDebug.BoolValue) {
		return;
	}

	float origin[3];
	GetClientAbsOrigin(client, origin);
	int survivors = 0;
	float nearest = -1.0;
	for (int i = 1; i <= MaxClients; i++) {
		if (!IsClientInGame(i) || GetClientTeam(i) != TEAM_SURVIVOR || !IsPlayerAlive(i)) {
			continue;
		}
		float pos[3];
		GetClientAbsOrigin(i, pos);
		float distance = GetVectorDistance(origin, pos);
		if (nearest < 0.0 || distance < nearest) {
			nearest = distance;
		}
		survivors++;
	}

	LogToFileEx(g_sLogPath, "%N class %d: %s %s (+%.3f s after materialize, recipients %d, survivors %d, nearest %.0f u)",
		client, GetEntProp(client, Prop_Send, "m_zombieClass"), decision, sample,
		GetGameTime() - g_flMaterializedAt[client], numClients, survivors, nearest);
}

bool PickCueSound(int zombieClass, char[] buffer, int maxlen) {
	switch (zombieClass) {
		case ZC_JOCKEY:  return PickFromArray(g_sJockeyCue, sizeof(g_sJockeyCue), buffer, maxlen);
		case ZC_SPITTER: return PickFromArray(g_sSpitterCue, sizeof(g_sSpitterCue), buffer, maxlen);
		case ZC_BOOMER:  return PickFromArray(g_sBoomerCue, sizeof(g_sBoomerCue), buffer, maxlen);
		case ZC_CHARGER: return PickFromArray(g_sChargerCue, sizeof(g_sChargerCue), buffer, maxlen);
		case ZC_SMOKER:  return PickFromArray(g_sSmokerCue, sizeof(g_sSmokerCue), buffer, maxlen);
	}

	return false;
}

bool PickFromArray(const char[][] sounds, int count, char[] buffer, int maxlen) {
	if (count <= 0) {
		return false;
	}

	strcopy(buffer, maxlen, sounds[GetRandomInt(0, count - 1)]);
	return buffer[0] != '\0';
}

void PrecacheCueArray(const char[][] sounds, int count) {
	for (int i = 0; i < count; i++) {
		if (sounds[i][0] != '\0') {
			PrecacheSound(sounds[i], true);
		}
	}
}
