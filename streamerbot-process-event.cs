using System;
using Newtonsoft.Json;

public class CPHInline
{
    public bool Execute()
    {
        string eventName; CPH.TryGetArg("processEventName", out eventName);
        string state; CPH.TryGetArg("processState", out state);
        string platform; CPH.TryGetArg("processPlatform", out platform);
        string fallbackCategory; CPH.TryGetArg("processCategory", out fallbackCategory);
        string twitchCategory; CPH.TryGetArg("processTwitchCategory", out twitchCategory);
        string youtubeCategory; CPH.TryGetArg("processYouTubeCategory", out youtubeCategory);

        eventName = Clean(eventName);
        state = Clean(state).ToLowerInvariant();
        platform = Clean(platform).ToLowerInvariant();
        fallbackCategory = Clean(fallbackCategory);
        twitchCategory = Clean(twitchCategory);
        youtubeCategory = Clean(youtubeCategory);

        if (state != "started")
        {
            SetResult(false, false, false, "skipped", "Only started process events change a category.");
            return true;
        }

        bool wantsTwitch = platform == "twitch" || platform == "both" || platform == "twitch+youtube";
        bool wantsYouTube = platform == "youtube" || platform == "both" || platform == "twitch+youtube";
        if (!wantsTwitch && !wantsYouTube)
        {
            SetResult(false, false, false, "error", "Unknown target platform.");
            CPH.LogWarn("FreakShow Process Event: Unknown target platform: " + platform);
            return false;
        }

        bool twitchChanged = false;
        bool youtubeChanged = false;
        string error = "";

        if (wantsTwitch)
        {
            string category = twitchCategory.Length > 0 ? twitchCategory : (wantsYouTube ? "" : fallbackCategory);
            if (category.Length == 0)
            {
                error = AddError(error, "Twitch category is empty.");
            }
            else
            {
                try
                {
                    twitchChanged = CPH.SetChannelGame(category) != null;
                    if (!twitchChanged)
                        error = AddError(error, "Twitch category was not found.");
                }
                catch (Exception)
                {
                    error = AddError(error, "Twitch: Kategorienwechsel fehlgeschlagen.");
                }
            }
        }

        if (wantsYouTube)
        {
            string category = youtubeCategory.Length > 0 ? youtubeCategory : (wantsTwitch ? "" : fallbackCategory);
            if (category.Length == 0)
            {
                error = AddError(error, "YouTube category is empty.");
            }
            else
            {
                try
                {
                    youtubeChanged = CPH.YouTubeSetCategory(category);
                    if (!youtubeChanged)
                        error = AddError(error, "YouTube category could not be changed.");
                }
                catch (Exception)
                {
                    error = AddError(error, "YouTube: Kategorienwechsel fehlgeschlagen.");
                }
            }
        }

        bool success = (!wantsTwitch || twitchChanged) && (!wantsYouTube || youtubeChanged);
        SetResult(success, twitchChanged, youtubeChanged, success ? "changed" : "error", error);

        string label = eventName.Length > 0 ? eventName : "Process event";
        if (success)
            CPH.LogInfo("FreakShow Process Event: " + label + " changed the selected channel category.");
        else
            CPH.LogWarn("FreakShow Process Event: " + label + " | " + error);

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

    private void SetResult(bool success, bool twitch, bool youtube, string result, string error)
    {
        CPH.SetArgument("processCategoryChanged", success);
        CPH.SetArgument("processTwitchCategoryChanged", twitch);
        CPH.SetArgument("processYouTubeCategoryChanged", youtube);
        CPH.SetArgument("processCategoryResult", result ?? "");
        CPH.SetArgument("processCategoryError", error ?? "");
        PublishResult(success, twitch, youtube, result == "changed" ? "accepted" : ((twitch || youtube) ? "partial" : result), error ?? "");
    }

    private void PublishResult(bool success, bool twitch, bool youtube, string result, string error)
    {
        string requestId;
        CPH.TryGetArg("freakShowRequestId", out requestId);
        if (string.IsNullOrWhiteSpace(requestId) || requestId.Length > 200) return;
        try
        {
            CPH.WebsocketBroadcastJson(JsonConvert.SerializeObject(new {
                freakShowEvent = "process.result", freakShowProtocol = 1, freakShowImportVersion = "1.1.0",
                freakShowRequestId = requestId, freakShowResult = new { success = success, result = result, error = error,
                platforms = new { twitch = twitch, youtube = youtube, kick = false }
            } }));
        }
        catch (Exception) { CPH.LogWarn("FreakShow: Ergebnis-Rueckmeldung fehlgeschlagen; keine Wiederholung."); }
    }
}
