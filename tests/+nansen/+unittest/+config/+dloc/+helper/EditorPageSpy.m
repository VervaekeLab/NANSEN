classdef EditorPageSpy < handle
%EditorPageSpy Stand-in for a page of the data location editor
%
%   nansen.config.dloc.DataLocationModelApp reads IsDirty of each page to
%   find out whether there are unsaved changes, asks pages two and three to
%   write their values to the data location model, and marks the pages
%   clean after the model is saved. This class has that interface without
%   any graphical components, and counts the requests to update the model.

    properties
        IsDirty (1,1) logical = false
    end

    properties (SetAccess = private)
        NumModelUpdates (1,1) double = 0
    end

    methods

        function updateDataLocationModel(obj)
            obj.NumModelUpdates = obj.NumModelUpdates + 1;
        end

        function markClean(obj)
            obj.IsDirty = false;
        end
    end
end
