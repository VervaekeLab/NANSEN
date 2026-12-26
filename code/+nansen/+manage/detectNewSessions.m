function newSessionArray = detectNewSessions(metaTable, dataLocationName)
%detectNewSessions Detect new sessions associated with a metatable
%
%   newSessionArray = detectNewSessions(metaTable, dataLocationName)
%   look for session folders based on the current datalocation model
%   (i.e current project) and make a list of session objects based on
%   folders. Session objects for all sessions that are not present in the
%   table is returned. The session objects are of the class that the
%   metatable creates its entries with: its ItemClassName, or its
%   MetaTableClass when ItemClassName is empty. This class must be
%   nansen.metadata.type.Session or a subclass of it. It is checked only
%   when session folders are found.
%
%   INPUTS:
%       metaTable : a session metatable
%       dataLocationName : (Optional) Name of datalocation. Default is 'all'

    import nansen.dataio.session.listSessionFolders
    import nansen.dataio.session.matchSessionFolders

    % Get current data location model. Todo: What if there are situations
    % where another datalocation model should be used?
    dataLocationModel = nansen.DataLocationModel();

    if nargin < 2 || isempty(dataLocationName)
        %dataLocationName = dataLocationModel.DefaultDataLocation;
        dataLocationName = 'all';
    end

    if ~strcmp(dataLocationName, 'all')
        msg = sprintf('Data location (%s) does not exist', dataLocationName);
        assert(any(dataLocationModel.containsItem(dataLocationName)), msg)
    end

    % % Use the folder structure to detect session folders.
    sessionFolders = listSessionFolders(dataLocationModel, 'all');
    sessionFolders = matchSessionFolders(dataLocationModel, sessionFolders);

    if isempty(sessionFolders)
        return
    end

    % New sessions are of the class that the table creates its entries
    % with, so that their columns match the rows of the table. The class
    % is checked here, where it is needed to construct the sessions.
    % matchSessionFolders raises NANSEN:DataIO:NoMatchingSessionFolders
    % above when there are no session folders, so a project without
    % session folders gets that error and none about its session class.
    sessionClassName = metaTable.ItemClassName;
    if isempty(sessionClassName)
        sessionClassName = metaTable.MetaTableClass;
    end
    validateSessionClass(sessionClassName, metaTable)
    sessionSchema = str2func(sessionClassName);

    args = {'DataLocationModel', dataLocationModel};

    % Create a list of session metadata objects
    numSessions = numel(sessionFolders);
    sessionArray = cell(numSessions, 1);
    for i = 1:numSessions
        sessionArray{i} = sessionSchema(sessionFolders(i), args{:});
    end

    sessionArray = cat(1, sessionArray{:});

    foundSessionIds = {sessionArray.sessionID};
    currentSessionIds = metaTable.entries{:, 'sessionID'};

    [~, iA] = setdiff( foundSessionIds, currentSessionIds, 'stable' );

    newSessionArray = sessionArray(iA);

    % todo: deprecated?
    sessionArray = validateDataLocationStruct(metaTable, ...
        sessionArray, dataLocationModel); % local function

    % Check for duplicate session IDs
    sessionIDs = {newSessionArray.sessionID};
    if numel(sessionIDs) ~= numel(unique(sessionIDs))
        [newSessionArray, wasCanceled] = nansen.manage.uiresolveDuplicateSessions(newSessionArray, []);
        % Todo: Rerun detection from here if sessions were resolved
        if wasCanceled
            newSessionArray = [];
            return
        end
    elseif any( cellfun('isempty', sessionIDs) )
        newSessionArray( cellfun('isempty', sessionIDs) ) = [];
    end
end

function sessionArray = validateDataLocationStruct(metaTable, sessionArray, dataLocationModel)

    % Make sure data location format is the same for the new sessions
    % Todo: This should not be necessary, just make sure from the get-go
    % that all datalocations structs are "extended"
    dataLocationOriginal = metaTable.entries{1, 'DataLocation'};
    if iscell(dataLocationOriginal)
        dataLocationOriginal = dataLocationOriginal{1};
    end

    fieldsOriginal = fieldnames(dataLocationOriginal);
    dataLocationNew = sessionArray(1).DataLocation;
    fieldNamesNew = fieldnames(dataLocationNew);

    if numel(fieldsOriginal) ~= numel(fieldNamesNew)
        if numel(fieldNamesNew) > numel(fieldsOriginal)
            for i = 1:numel(sessionArray)
                sessionArray(i).DataLocation = ...
                    dataLocationModel.reduceDataLocationInfo(...
                    sessionArray(i).DataLocation);
            end
        else
            error('Not implemented yet. Please report')
        end
    end
end

function validateSessionClass(className, metaTable)
%validateSessionClass Error unless a class is nansen.metadata.type.Session or a subclass of it
%
%   detectNewSessions creates each session by passing a session folder
%   struct and the DataLocationModel to the class constructor, which are
%   the inputs of the nansen.metadata.type.Session constructor. The class
%   must therefore be nansen.metadata.type.Session or a subclass of it,
%   and it must be on the MATLAB path.

    arguments
        className {mustBeTextScalar}
        metaTable (1,1) nansen.metadata.MetaTable
    end

    sessionClass = meta.class.fromName(className);
    if isempty(sessionClass) || ~(sessionClass <= ?nansen.metadata.type.Session)
        error("NANSEN:DetectNewSessions:InvalidSessionClass", ...
            "Cannot create sessions for the metatable ""%s"" because its session class ""%s"" " + ...
            "is not nansen.metadata.type.Session or a subclass of it on the MATLAB path. " + ...
            "Add the folder that defines the class to the MATLAB path, or detect sessions " + ...
            "for a metatable whose class derives from nansen.metadata.type.Session.", ...
            metaTable.MetaTableName, className)
    end
end
