using System;
using System.Collections.Generic;
using System.Web.Script.Serialization;
using FreakShowObs;
class ObsConnectionHarness {
  static int Main(string[] args) {
    var json = new JavaScriptSerializer();
    using (var connection = new Connection(int.Parse(args[0]))) {
      string line;
      while ((line = Console.ReadLine()) != null) {
        try {
          var input = json.Deserialize<Dictionary<string, object>>(line);
          var command = (string)input["command"];
          string result;
          if (command == "configure") { connection.Configure(json.Serialize(input["config"]), (string)input["password"]); result = "{\"ok\":true}"; }
          else if (command == "status") result = connection.GetStatusJson();
          else if (command == "scenes") result = connection.GetScenesJson();
          else if (command == "session") result = connection.GetSessionJson((string)input["scene"], (string)input["origin"], (string)input["ip"]);
          else if (command == "disconnect") { connection.Disconnect(); result = "{\"ok\":true}"; }
          else if (command == "quit") return 0;
          else throw new Exception("Unknown command");
          Console.WriteLine(result);
        } catch { Console.WriteLine("{\"error\":\"request failed\"}"); }
      }
    }
    return 0;
  }
}
