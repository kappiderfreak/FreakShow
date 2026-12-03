using System;
using System.Collections.Generic;
using Newtonsoft.Json;

public class CPHInline
{
    public bool Execute()
    {
        string message, platforms;
        bool dryRun = false;
        object rawDryRun;
        CPH.TryGetArg("message", out message);
        CPH.TryGetArg("platforms", out platforms);
        if (CPH.TryGetArg<object>("dryRun", out rawDryRun))
        {
            if (rawDryRun is bool) dryRun = (bool)rawDryRun;
            else
            {
                string flag = rawDryRun as string;
                // JSON callers may supply integer 1/0. Do not stringify arbitrary objects.
                if (rawDryRun is byte || rawDryRun is sbyte || rawDryRun is short || rawDryRun is ushort ||
                    rawDryRun is int || rawDryRun is uint || rawDryRun is long || rawDryRun is ulong)
                    flag = rawDryRun.ToString();
                flag = (flag ?? "").Trim();
                if (flag.Equals("true", StringComparison.OrdinalIgnoreCase) || flag == "1") dryRun = true;
                else if (flag.Equals("false", StringComparison.OrdinalIgnoreCase) || flag == "0") dryRun = false;
                else return Finish(false, false, false, false, "error", "dryRun muss true/false oder 1/0 sein.", false, 0, 0, 0);
            }
        }
        if (string.IsNullOrWhiteSpace(platforms)) CPH.TryGetArg("platform", out platforms);
        message = (message ?? "").Trim();
        platforms = (platforms ?? "").Trim();
        bool wantsTwitch = false, wantsYouTube = false, wantsKick = false, unknown = false;
        foreach (string value in platforms.Split(new[] { ',', ';', '|', ' ' }, StringSplitOptions.RemoveEmptyEntries))
        {
            string platform = value.Trim().ToLowerInvariant();
            if (platform == "twitch") wantsTwitch = true;
            else if (platform == "youtube" || platform == "yt") wantsYouTube = true;
            else if (platform == "kick") wantsKick = true;
            else unknown = true;
        }
        string validationError = "";
        if (message.Length == 0) validationError = "Die Nachricht ist leer.";
        else if (message.Length > 500) validationError = "Die Nachricht darf hoechstens 500 Zeichen enthalten.";
        else if (unknown) validationError = "Unbekannte Zielplattform.";
        else if (!wantsTwitch && !wantsYouTube && !wantsKick) validationError = "Keine gueltige Plattform ausgewaehlt.";
        if (validationError.Length > 0)
            return Finish(false, false, false, false, "error", validationError, dryRun, 0, 0, 0);

        bool acceptedTwitch = false, acceptedYouTube = false, acceptedKick = false;
        int attempted = 0, accepted = 0, failed = 0;
        var errors = new List<string>();
        if (wantsTwitch && !dryRun)
        {
            try { CPH.SendMessage(message, false); acceptedTwitch = true; }
            catch (Exception) { errors.Add("Twitch: Sendeaufruf fehlgeschlagen."); }
        }
        if (wantsYouTube)
        {
            try
            {
                var broadcasts = CPH.YouTubeGetMonitoredBroadcasts();
                if (broadcasts == null || broadcasts.Count == 0)
                    errors.Add("YouTube: Kein ueberwachter Broadcast aktiv.");
                else if (!dryRun)
                {
                    foreach (var broadcast in broadcasts)
                    {
                        attempted++;
                        try
                        {
                            // Preserve account/fallback selection; never retry the CPH send call.
                            CPH.SendYouTubeMessage(message, false, true, broadcast.Id);
                            accepted++;
                        }
                        catch (Exception) { failed++; }
                    }
                    acceptedYouTube = accepted > 0;
                    if (failed > 0) errors.Add("YouTube: Mindestens ein Broadcast-Sendeaufruf fehlgeschlagen.");
                }
            }
            catch (Exception) { errors.Add("YouTube: Broadcast-Abfrage fehlgeschlagen."); }
        }
        if (wantsKick && !dryRun)
        {
            try { CPH.SendKickMessage(message, false); acceptedKick = true; }
            catch (Exception) { errors.Add("Kick: Sendeaufruf fehlgeschlagen."); }
        }
        bool success = errors.Count == 0;
        bool anyAccepted = acceptedTwitch || acceptedYouTube || acceptedKick;
        string result = success ? (dryRun ? "dry-run" : "accepted") : (anyAccepted ? "partial" : "error");
        return Finish(success, acceptedTwitch, acceptedYouTube, acceptedKick, result, string.Join(" | ", errors), dryRun, attempted, accepted, failed);
    }

    private bool Finish(bool success, bool twitch, bool youtube, bool kick, string result, string error, bool dryRun, int attempted, int accepted, int failed)
    {
        // Legacy Sent fields mean an accepted CPH call, never a delivery receipt.
        CPH.SetArgument("freakShowChatSentTwitch", twitch);
        CPH.SetArgument("freakShowChatSentYouTube", youtube);
        CPH.SetArgument("freakShowChatSentKick", kick);
        CPH.SetArgument("freakShowChatSuccess", success);
        CPH.SetArgument("freakShowChatError", error);
        CPH.SetArgument("freakShowChatResult", result);
        CPH.SetArgument("freakShowChatDryRun", dryRun);
        CPH.SetArgument("freakShowChatYouTubeAttempted", attempted);
        CPH.SetArgument("freakShowChatYouTubeAccepted", accepted);
        CPH.SetArgument("freakShowChatYouTubeFailed", failed);
        string requestId;
        CPH.TryGetArg("freakShowRequestId", out requestId);
        if (!string.IsNullOrWhiteSpace(requestId) && requestId.Length <= 200)
        {
            try
            {
                CPH.WebsocketBroadcastJson(JsonConvert.SerializeObject(new {
                    freakShowEvent = "chat.result", freakShowProtocol = 1, freakShowImportVersion = "1.1.0",
                    freakShowRequestId = requestId, freakShowResult = new { success = success, result = result, error = error,
                    platforms = new { twitch = twitch, youtube = youtube, kick = kick },
                    youtube = new { attempted = attempted, accepted = accepted, failed = failed }, dryRun = dryRun
                } }));
            }
            catch (Exception) { CPH.LogWarn("FreakShow Chat Sender: Ergebnis-Rueckmeldung fehlgeschlagen; kein erneuter Versand."); }
        }
        if (!success) CPH.LogWarn("FreakShow Chat Sender: " + result + " | " + error);
        return success;
    }
}
