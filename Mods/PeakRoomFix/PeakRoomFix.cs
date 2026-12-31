// PEAK Room Fix: a small BepInEx 5 mod for PEAK (checked with PEAK 3.2.0).
//
// 1. Join with a room code at any time.
//    PEAK keeps its maps in packs of 32 and loads only the pack of the day. A Steam invite loads the
//    friend's pack first, a typed room code does not. If the friend already plays on another pack, Unity
//    cannot find the map and the loading screen stays for 200 seconds. This mod loads the pack first.
//
// 2. Show the room code in the pause menu.
//    PEAK's own setting "Hide room code" starts as On, so the menu shows "COPY CODE" and not the code.
//    This mod makes it start as Off. A choice the player made in PEAK's settings stays as it is.
using System;
using System.Collections;
using System.Runtime.CompilerServices;
using BepInEx;
using BepInEx.Logging;
using HarmonyLib;
using Photon.Pun;
using UnityEngine;
using Zorro.Settings;

namespace PeakRoomFix
{
    [BepInPlugin("app.unwine.peakroomfix", "PEAK Room Fix", "1.0.0")]
    public class Plugin : BaseUnityPlugin
    {
        const float LongestWait = 90f;

        static Plugin self;
        static ManualLogSource log;
        static string waitingFor;   // the map whose pack is loading now
        static bool passOn;         // true while this mod itself starts the map

        void Awake()
        {
            self = this;
            log = Logger;
            var harmony = new Harmony("app.unwine.peakroomfix");
            // Each repair stands alone: if a PEAK update moves one, the other still works.
            Patch("join with a room code", () => harmony.Patch(
                AccessTools.Method(typeof(PhotonNetwork), "LoadLevel", new[] { typeof(string) }),
                prefix: new HarmonyMethod(typeof(Plugin), "BeforeLoadLevel")));
            Patch("show the room code", () => harmony.Patch(
                AccessTools.Method(AccessTools.TypeByName("HideRoomCodeSetting"), "GetDefaultValue"),
                postfix: new HarmonyMethod(typeof(Plugin), "ShowRoomCode")));
        }

        static void Patch(string what, Action apply)
        {
            try { apply(); log.LogInfo("Ready: " + what); }
            catch (Exception e) { log.LogWarning("Not active: " + what + ". PEAK has changed. " + e.Message); }
        }

        // OffOnMode: 0 is Off, 1 is On.
        static void ShowRoomCode(ref OffOnMode __result) { __result = (OffOnMode)0; }

        // Returns false to hold the map back until its pack is there.
        static bool BeforeLoadLevel(string levelName)
        {
            if (passOn || levelName == null || !levelName.StartsWith("Level_")) return true;
            if (waitingFor == levelName) return false;
            try
            {
                int index;
                if (Application.CanStreamedLevelBeLoaded(levelName) || !int.TryParse(levelName.Substring(6), out index)) return true;
                var stillLoading = StartPack(index);
                if (stillLoading == null) return true;
                log.LogInfo(levelName + " is not in the map pack of the day. Loading its pack first.");
                waitingFor = levelName;
                // Same as Photon does for a map load: hold the room's messages until the map is there.
                PhotonNetwork.IsMessageQueueRunning = false;
                self.StartCoroutine(LoadPackThenMap(levelName, stillLoading));
                return false;
            }
            catch (Exception e)
            {
                log.LogWarning("Could not load the map pack: " + e);
                return true;
            }
        }

        [MethodImpl(MethodImplOptions.NoInlining)]
        static Func<bool> StartPack(int index)
        {
            var pack = GameHandler.GetService<MapBundleService>().LoadBundlesNearestIndex(index, false);
            if (pack == null) return null;
            return () => pack.Loading;
        }

        static IEnumerator LoadPackThenMap(string levelName, Func<bool> stillLoading)
        {
            float start = Time.realtimeSinceStartup;
            while (stillLoading() && Time.realtimeSinceStartup - start < LongestWait) yield return null;
            // Another map was asked for in the meantime: that one goes on.
            if (waitingFor != levelName) yield break;
            waitingFor = null;
            if (PhotonNetwork.CurrentRoom == null)
            {
                log.LogInfo("The room is gone, so " + levelName + " does not start.");
                PhotonNetwork.IsMessageQueueRunning = true;
                yield break;
            }
            log.LogInfo("Map pack ready after " + (Time.realtimeSinceStartup - start).ToString("0.0") + " s. Starting " + levelName + ".");
            passOn = true;
            try { PhotonNetwork.LoadLevel(levelName); }
            finally { passOn = false; }
        }
    }
}
