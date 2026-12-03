using System;
using Newtonsoft.Json;

public class CPHInline
{
    public bool Execute()
    {
        string platform; CPH.TryGetArg("manualPlatform", out platform);
        string category; CPH.TryGetArg("manualCategory", out category);
        string twitchCategory; CPH.TryGetArg("manualTwitchCategory", out twitchCategory);
        string youtubeCategory; CPH.TryGetArg("manualYouTubeCategory", out youtubeCategory);

        platform = Clean(platform).ToLowerInvariant();
        category = Clean(category);
        twitchCategory = Clean(twitchCategory);
        youtubeCategory = Clean(youtubeCategory);

        // Direkt per Hotkey/Stream Deck aufgerufen: Twitch -> Just Chatting.
        if (platform.Length == 0) platform = "twitch";
        if (category.Length == 0) category = "Just Chatting";
        if (twitchCategory.Length == 0) twitchCategory = category;
        if (youtubeCategory.Length == 0) youtubeCategory = "People & Blogs";

        bool wantsTwitch = platform == "twitch" || platform == "both" || platform == "twitch+youtube";
        bool wantsYouTube = platform == "youtube" || platform == "both" || platform == "twitch+youtube";
        bool twitchChanged = false;
        bool youtubeChanged = false;
        string error = (wantsTwitch || wantsYouTube) ? "" : "Unknown target platform.";

        if (wantsTwitch)
        {
            try
            {
                twitchChanged = CPH.SetChannelGame(twitchCategory) != null;
                if (!twitchChanged) error = AddError(error, "Twitch category was not found.");
            }
            catch (Exception)
            {
                error = AddError(error, "Twitch: Kategorienwechsel fehlgeschlagen.");
            }
        }

        if (wantsYouTube)
        {
            try
            {
                youtubeChanged = CPH.YouTubeSetCategory(youtubeCategory);
                if (!youtubeChanged) error = AddError(error, "YouTube category could not be changed.");
            }
            catch (Exception)
            {
                error = AddError(error, "YouTube: Kategorienwechsel fehlgeschlagen.");
            }
        }

        bool success = (wantsTwitch || wantsYouTube)
            && (!wantsTwitch || twitchChanged)
            && (!wantsYouTube || youtubeChanged);

        CPH.SetArgument("manualCategoryChanged", success);
        CPH.SetArgument("manualTwitchCategoryChanged", twitchChanged);
        CPH.SetArgument("manualYouTubeCategoryChanged", youtubeChanged);
        CPH.SetArgument("manualCategoryResult", success ? "changed" : "error");
        CPH.SetArgument("manualCategoryError", error);
        PublishResult(success, twitchChanged, youtubeChanged, success ? "accepted" : ((twitchChanged || youtubeChanged) ? "partial" : "error"), error);

        if (success)
            CPH.LogInfo("FreakShow: Manual category switch completed (" + platform + ").");
        else
            CPH.LogWarn("FreakShow: Manual category switch failed. " + error);

        return success;
    }

    private static string Clean(string value)
    {
        return (value ?? "").Trim();
    }

    private static string AddError(string existing, string next)
    {
        if (string.IsNullOrWhiteSpace(existing)) return next ?? "";
        if (string.IsNullOrWhiteSpace(next)) return existing;
        return existing + " | " + next;
    }

    private void PublishResult(bool success, bool twitch, bool youtube, string result, string error)
    {
        string requestId;
        CPH.TryGetArg("freakShowRequestId", out requestId);
        if (string.IsNullOrWhiteSpace(requestId) || requestId.Length > 200) return;
        try
        {
            CPH.WebsocketBroadcastJson(JsonConvert.SerializeObject(new {
                freakShowEvent = "manual.result", freakShowProtocol = 1, freakShowImportVersion = "1.1.0",
                freakShowRequestId = requestId, freakShowResult = new { success = success, result = result, error = error,
                platforms = new { twitch = twitch, youtube = youtube, kick = false }
            } }));
        }
        catch (Exception) { CPH.LogWarn("FreakShow: Ergebnis-Rueckmeldung fehlgeschlagen; keine Wiederholung."); }
    }
}
