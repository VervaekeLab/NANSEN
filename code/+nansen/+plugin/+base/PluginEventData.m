classdef PluginEventData < event.EventData
%PluginEventData Payload for registry plugin events.
%
%   Carries the id of the affected plugin and, for PluginAdded and
%   PluginChanged events, its entry. Entry is empty for PluginRemoved
%   events.

    properties (SetAccess = immutable)
        Entry   % Plugin entry struct (Added / Changed events)
        PluginId (1,1) string = ""  % Id of the plugin
    end

    methods
        function obj = PluginEventData(entry, pluginId)
            arguments
                entry   struct = struct.empty
                pluginId (1,1) string = ""
            end
            obj.Entry = entry;
            obj.PluginId = pluginId;
        end
    end
end
