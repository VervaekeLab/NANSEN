classdef MetaTable < handle & nansen.metadata.mixin.VersionedFile
% MetaTable Class interface for creating and working with MetaTables
%
%   MetaTables can be either master or dummy MetaTables. A master
%   MetaTable contains all the actual data entries whereas a dummy
%   MetaTable contains pointers to entries of a master MetaTable.
%
%   A dummy MetaTable can typically contain a subset of members from the
%   master MetaTable, but updates to entries in a dummy will update the
%   data in the master MetaTable.
%
%   Therefore, it also follows that if changes are made either on the
%   master MetaTable or another dummy MetaTable, those changes will be
%   available on all MetaTables linked to that master.
%
%   MetaTable is a handle class — all references to the same instance
%   share state. Data is additionally persisted to disk via VersionedFile.

    properties (SetAccess=private, SetObservable)
        IsModified = false;
    end

    properties (SetAccess = private)

        IsMaster = true

        MetaTableKey = '';
        MetaTableName = '';

        % MetaTableMembers - cell array of character vectors representing
        % unique identifiers for all entries of the table
        MetaTableMembers = {} % Todo: enforce cell of char

        % MetaTableVariables - List of table variables. Tracks which variables
        % were present at last synchronization. Used by
        % Project.synchronizeMetaTableVariables to detect new or removed
        % variables on first-time initialization of a metatable.
        MetaTableVariables (:,1) string
    end

    % MetaObject caching properties
    properties (Access = private)
        % MetaObjectCache - containers.Map keyed by normalised ID (char).
        % Value is the cached meta object (MetadataEntity handle or struct).
        % Initialised as an empty Map in the constructor.
        MetaObjectCache containers.Map
        IsUpdatingEntries = false
    end

    properties (SetAccess = private)
        ItemClassName = '';
        MetaTableClass = '';
        MetaTableIdVarname = '';
    end

    properties (Dependent)
        VariableNames
    end

    % Public properties to access MetaTable contents
    properties (SetAccess = protected)
        members             % IDs for MetaTable entries
        entries table       % MetaTable entries
    end

    properties (Dependent = true, Hidden = true)
        SchemaIdName % The property name for id of a schema/object of this table
    end

    properties (Constant, Access = private) % Variable names for export

        % These are variables that will be saved to a MetaTable mat file.
        FILEVARS = struct(  'MetaTableMembers', {{}}, ...
                            'MetaTableEntries', {{}}, ...
                            'MetaTableVariables', {{}});

        % These are variables that will be saved to the MetaTableCatalog.
        CATALOG_VARIABLES = struct( ...
            'IsMaster', false, ...
            'MetaTableName', '', ...
            'MetaTableClass', '', ...
            'ItemClassName', '', ...    % Which specific class to use to create instances
            'MetaTableIdVarname', '', ...
            'MetaTableKey', '', ...
            'FileName', '', ...
            'IsDefault', false ...
            );
    end

    events
        TableEntryChanged
        EntryAdded
        EntryRemoved
        TableReloadedFromDisk
    end

    methods % Structor

        function obj = MetaTable(metadata, propValues)
            arguments
                metadata table = table.empty
                propValues.MetaTableClass
                propValues.ItemClassName
                propValues.MetaTableIdVarname
            end

            obj.MetaObjectCache = containers.Map('KeyType', 'char', 'ValueType', 'any');

            if ~isempty(metadata)
                obj.entries = metadata;
            end

            propFields = fieldnames(propValues);
            for i = 1:numel(propFields)
                obj.(propFields{i}) = propValues.(propFields{i});
            end
        end
    end

    methods
        function tf = hasSameMasterKey(obj, otherMetaTable)
        %hasSameMasterKey Check if two MetaTables share the same master key
            tf = strcmp(obj.MetaTableKey, otherMetaTable.MetaTableKey);
        end

        function tf = isClean(obj)
           tf = ~obj.IsModified;
        end

        function markClean(obj)
            obj.IsModified = false;
        end

        function schemaIdName = get.SchemaIdName(obj)
        %GET.SCHEMAIDNAME Get the propertyname of the ID of current schema
            if ~isempty(obj.MetaTableIdVarname)
                schemaIdName = obj.MetaTableIdVarname;
            else
                try
                    schemaIdName = nansen.internal.introspection.getConstantPropertyValue(obj.MetaTableClass, 'IDNAME');
                catch
                    schemaIdName = 'id';
                end
            end
        end

        function variableNames = get.VariableNames(obj)
            variableNames = obj.entries.Properties.VariableNames;
        end

        function members = get.members(obj)
            members = obj.MetaTableMembers;
        end

        function set.entries(obj, value)
            obj.entries = value;
            obj.onEntriesChanged()
        end

        function set.MetaTableIdVarname(obj, value)
            obj.MetaTableIdVarname = value;
            obj.postSetMetaTableIdVarname()
        end

        function postSetMetaTableIdVarname(obj)
            if ~isempty(obj.entries)
                obj.MetaTableMembers = obj.entries.(obj.SchemaIdName);
            end
        end

        function typeName = getTableType(obj)
            typeName = utility.string.getSimpleClassName(obj.MetaTableClass);
        end

        function setMetaTableVariables(obj, variableNames)
        %setMetaTableVariables Set the MetaTableVariables property
        %
        %   Used by external callers (e.g. Project.synchronizeMetaTableVariables)
        %   to update the list of known table variables after synchronization.
            obj.MetaTableVariables = variableNames;
        end

        function variableName = getVariableName(obj, colIndex)
            variableName = obj.entries.Properties.VariableNames{colIndex};
        end

        function setAsMaster(obj)
        %setAsMaster Set this MetaTable as a master MetaTable
            obj.IsMaster = true;
        end

        function setAsDummy(obj)
        %setAsDummy Set this MetaTable as a dummy MetaTable linked to a master
        %
        %   Sets IsMaster to false. The MetaTableKey must be assigned
        %   separately to link this table to its master.
            obj.IsMaster = false;
        end

        function name = createDefaultName(obj)
        %createDefaultName Set a default name for the metatable.

            schemaName = obj.MetaTableClass;
            schemaNameSplit = strsplit(schemaName, '.');
            metaTableName = schemaNameSplit{end};

            if nargout
                name = metaTableName;
            else
                obj.MetaTableName = metaTableName;
            end
        end

% % % %  Methods for saving/loading MetaTable from/to file

        % Load contents of MetaTable file
        % Todo: Check if file is present in MetaTable Catalog

        function wasSaved = save(obj, force)
        %save Save MetaTable to file
        %
        %   Note: MetaTables are not saved directly as class instances,
        %   instead the entries are saved as a table and the entry ids
        %   (members) are saved as a cell array. This way, the MetaTables
        %   can be read even if the MetaTable class is not on Matlabs path.

            if nargin < 2; force = false; end

            if isempty(obj.filepath)
                error('NANSEN:MetaTable:NoFilepath', ...
                    ['Cannot save: filepath is not set. ', ...
                     'Use MetaTableCatalog.registerMetaTable() to register ', ...
                     'a new MetaTable before saving.'])
            end

            wasSaved = save@nansen.metadata.mixin.VersionedFile(obj, force);
            if wasSaved
                fprintf('MetaTable saved to %s\n', obj.filepath)
                % The table is saved; a copy that cannot be written, or
                % a project preference that cannot be read, is reported
                % without failing the save
                try
                    if obj.isCsvCopyEnabled()
                        obj.writeCsvCopy()
                    end
                catch exception
                    warning('NANSEN:MetaTable:CsvCopyFailed', ...
                        'The table was saved, but no CSV copy was written to "%s": %s', ...
                        obj.csvCopyFilePath(), exception.message)
                end
            end

            if ~nargout; clear wasSaved; end
        end

        function csvFilePath = writeCsvCopy(obj)
        %writeCsvCopy Write the table's entries to a CSV file next to its .mat file
        %
        %   csvFilePath = metaTable.writeCsvCopy() writes the entries to a
        %   CSV file with the name of the table's file, for reading the
        %   table without MATLAB. Columns of text, numbers, logical values
        %   and dates are copied. The DataLocation column becomes one column
        %   per data location, DataLocation_<name>, with the path of the
        %   row's folder or file there, empty where the row has none.
        %   Columns of other values, such as Progress and Notebook, are left
        %   out.
        %
        %   The paths are those of the computer that writes the copy: a
        %   data location whose root path differs between computers gives
        %   different paths, and one without a root path on this computer
        %   gives empty cells.
        %
        %   save writes the copy after each save when the table belongs to
        %   the current project and its preference WriteMetaTableCsvCopies
        %   is true (Project.setWriteMetaTableCsvCopies). The copy holds the
        %   table as of the last save of that table object. A table that
        %   takes its rows from a master table is brought up to date when
        %   it is loaded, and its copy only when it is saved.

            csvFilePath = obj.csvCopyFilePath();
            writetable(tableForCsv(obj.entries), csvFilePath)

            if ~nargout; clear csvFilePath; end
        end

        function load(obj)
        %load Load a MetaTable from file
        %
        %   Delegates to VersionedFile.load(). MetaTable-specific validation
        %   (checking for MetaTableClass field) happens in fromFileStruct().
            load@nansen.metadata.mixin.VersionedFile(obj);
        end

        function S = toStruct(obj, source)
        %toStruct Add property values from class to struct for saving.
        %
        %   This function can create a struct for saving either to
        %   MetaTable Catalog or to MetaTable file. This is specified
        %   in optional input.
        %
        % Input:
        %   Source (char) : 'metatable_catalog' | 'metatable_file' (default)

            if nargin < 2
                source = 'metatable_file';
            end

            switch source
                case 'metatable_catalog'
                    S = obj.CATALOG_VARIABLES;

                case 'metatable_file'
                    S = obj.FILEVARS;
                    f = fieldnames(obj.CATALOG_VARIABLES);

                    % Append CATALOG_VARIABLES to FILEVARS
                    for i = 1:length(f)
                        S.(f{i}) = obj.CATALOG_VARIABLES.(f{i});
                    end
            end

            varNames = fieldnames(S);

            for i = 1:numel(varNames)
                switch varNames{i}

                    case 'MetaTableClass'
                        S.MetaTableClass = obj.MetaTableClass;

                    case 'MetaTableEntries'
                        S.MetaTableEntries = obj.entries;

                    case 'FileName'
                        [~, S.FileName] = fileparts(obj.filepath);
                        S.FileName = strcat(S.FileName, '.mat');

                    case 'IsDefault'
                        % This is not a property of MetaTable object

                    otherwise
                        S.(varNames{i}) = obj.(varNames{i});
                end
            end
        end

        function fromStruct(obj, S)
        %fromStruct Reverse of toStruct function

            varNames = fieldnames(S);

            for i = 1:numel(varNames)
                switch varNames{i}
                    case {'SavePath', 'FileName', 'IsDefault'}
                        % These are also not assigned
                    case 'MetaTableEntries'
                        % Entries arrive here from the table's own file and
                        % from its master, in the stored form. Expanding at
                        % this one point keeps every path that fills the
                        % table from a file consistent.
                        obj.entries = obj.expandDataLocationColumn(S.MetaTableEntries);
                    otherwise
                        obj.(varNames{i}) = S.(varNames{i});
                end
            end
        end

        function columnIndex = getColumnIndex(obj, columnName)
        %getColumnIndex Get column index for given column name
            isMatch = strcmp(obj.entries.Properties.VariableNames, columnName);
            if any(isMatch)
                columnIndex = find(isMatch);
            else
                error('NANSEN:MetaTable:ColumnNotFound', ...
                    'Column with name "%s" does not exist in table', columnName)
            end
        end

        function T = getFormattedTableData(obj, columnIndices, rowIndices, displayContext)
        %getFormattedTableData Format table cells for UI display.
            if nargin < 2 || isempty(columnIndices); columnIndices = 1:size(obj.entries, 2); end
            if nargin < 3 || isempty(rowIndices); rowIndices = 1:size(obj.entries, 1); end
            if nargin < 4; displayContext = 'legacy'; end

            T = nansen.metadata.utility.formatTableForDisplay(...
                obj, columnIndices, rowIndices, displayContext);
        end

% % % % Methods for modifying entries

        function tf = isVariable(obj, varName)
            tf = any(strcmp(varName, obj.entries.Properties.VariableNames));
        end

        function addTableVariable(obj, variableName, initValue)
        %addTableVariable Add a variable as a new column of the table
        %
        %   addTableVariable(obj, variableName, initValue) adds a new
        %   variable to the table and initializes all column values to the
        %   initValue.
        %
        %   Note: This method changes the table structure and does not emit
        %   a table-change event. Callers that maintain views should refresh
        %   them after adding variables.

        % Todo: Make method for adding multiple variables in one go, i.e
        % allow "variableName" and "initValue" to be cell arrays.

            if ~obj.IsMaster
                obj.applyAddTableVariableToMaster(variableName, initValue)
            end

            variableName = char(variableName);
            cleanup = obj.beginEntriesUpdate(); %#ok<NASGU>
            [obj.entries{:, variableName}] = deal(initValue);

            clear cleanup

            obj.onEntriesChanged()
            obj.refreshCacheOnVariableAdded(variableName)
        end

        function removeTableVariable(obj, variableName)
        %removeTableVariable Remove a variable from the table
        %
        %   Note: This method changes the table structure and does not emit
        %   a table-change event. Callers that maintain views should refresh
        %   them after removing variables.

            if ~obj.IsMaster
                obj.applyRemoveTableVariableFromMaster(variableName)
            end

            variableName = char(variableName);
            cleanup = obj.beginEntriesUpdate(); %#ok<NASGU>
            obj.entries(:, variableName) = [];
            clear cleanup

            obj.onEntriesChanged()
            obj.refreshCacheOnVariableRemoved(variableName)
        end

        function addTable(obj, T, options)
        %addTable Add table rows to the MetaTable
        %
        %   addTable(obj, T) adds rows from a table directly to the
        %   MetaTable. If the table is missing ID values, UUIDs will be
        %   generated automatically. This is useful for importing data
        %   from external sources or merging MetaTables.

            % Set MetaTable class if this is the first time entries are added

            arguments
                obj (1,1) nansen.metadata.MetaTable
                T (:,:) table
                options.AutoUpdateValues (1,1) logical = true
            end

            if isempty(obj.MetaTableMembers)
                if isempty(obj.MetaTableClass) % Don't override if already set
                    obj.MetaTableClass = 'table';
                end
            end

            idName = obj.SchemaIdName;

            % Check if table has ID column, generate UUIDs if missing
            if any(strcmp(T.Properties.VariableNames, idName))
                % IDs exist, no action needed
            else
                % Generate UUIDs for all rows
                newEntryIds = arrayfun(@(i) nansen.util.getuuid, 1:height(T), 'uni', 0);
                T.(idName) = newEntryIds';
            end

            % Use common append logic
            obj.appendTableRows(T, "AutoUpdateValues", options.AutoUpdateValues);
        end

        % Add entry/entries to MetaTable table
        function addEntries(obj, newEntries, options)
        %addEntries Add schema object entries to the MetaTable
        %
        %   addEntries(obj, newEntries) adds one or more schema objects
        %   to the MetaTable. The schema objects are validated to ensure
        %   they inherit from MetadataEntity and match the MetaTable's class,
        %   then converted to a table and appended.

            % Make sure entries are based on the MetadataEntity class.

            arguments
                obj (1,1) nansen.metadata.MetaTable
                newEntries
                options.AutoUpdateValues (1,1) logical = true
            end

            isValid = isa(newEntries, 'nansen.metadata.abstract.MetadataEntity');
            message = 'MetaTable entries must inherit from the MetadataEntity class';

            assert(isValid, message)

            % If this is the first time entries are added, set the
            % MetaTable class property. Otherwise, validate class match.
            if isempty(obj.MetaTableMembers)
                if isempty(obj.MetaTableClass) % Don't override if already set
                    obj.MetaTableClass = class(newEntries);
                end
            else
                msg = sprintf(['Class of entries (%s) do not match ', ...
                    'the class of the MetaTable (%s)'], class(newEntries), ...
                    obj.MetaTableClass);
                assert(isa(newEntries, obj.MetaTableClass), msg)
            end

            % Convert schema objects to a table
            newTableRows = newEntries.makeTable();

            % Use common append logic
            obj.appendTableRows(newTableRows, "AutoUpdateValues", options.AutoUpdateValues);
        end

        function entries = getEntry(obj, listOfEntryIds)
        %getEntry Get entry/entries from the entry IDs.
            listOfEntryIds = obj.normalizeIdentifier(listOfEntryIds);
            [~, IND, ~] = intersect(obj.members, listOfEntryIds);
            entries = obj.entries(IND, :);
        end

        function entryIndex = getIndexById(obj, objectId)
            idName = obj.SchemaIdName;
            allIds = obj.entries.(idName);

            entryIndex = find( strcmp(allIds, objectId) );
        end

        function editEntries(obj, rowInd, varName, newValue, options)
        %editEntries Edit entries given some parameters.
        %
        %   editEntries(obj, rowInd, varName, newValue) writes newValue into
        %   the given rows/column of the entries table and repairs any
        %   cached metaObjects for the edited rows.
        %
        %   editEntries(..., RefreshCache=false) skips cache repair.
        %   Use this only when the edit originates from a live metaObject
        %   (e.g. a property-set sync), where the cached object is already up
        %   to date.

            arguments
                obj
                rowInd
                varName
                newValue
                options.RefreshCache (1,1) logical = true
            end

            obj.assignEntries(rowInd, varName, newValue, ...
                RefreshCache=options.RefreshCache)
            obj.notifyEntryChanged(rowInd, varName)
        end

        function replaceDataColumn(obj, columnName, columnValues)
        %replaceDataColumn Replace all values of a data column.

            assert(numel(columnValues) == height(obj.entries), ...
                ['columnValues must have one element for each metatable row. ', ...
                 'The metatable has %d rows, but columnValues has %d elements.'], ...
                height(obj.entries), numel(columnValues))

            rowInd = 1:height(obj.entries);
            obj.assignEntries(rowInd, columnName, columnValues, ...
                AllowColumnTypeChange=true)
            obj.notifyEntryChanged(':', columnName)
        end
    end

    methods (Access = {?nansen.App})
        function editEntriesFromTable(obj, rowInd, varName, newValue)
        %editEntriesFromTable Apply an edit that already originated in a table UI

            obj.assignEntries(rowInd, varName, newValue)
        end
    end

    methods (Access = private)
        function applyAddTableVariableToMaster(obj, variableName, initValue)
        %applyAddTableVariableToMaster Propagate addTableVariable to master
        %
        %   Opens the master MetaTable, adds the variable, and saves. Called
        %   by addTableVariable when obj is a dummy MetaTable.

            catalog = nansen.metadata.MetaTableCatalog();
            masterFilePath = catalog.getMasterFilePath(obj.MetaTableKey);
            masterMT = nansen.metadata.MetaTable.open(masterFilePath);
            masterMT.addTableVariable(variableName, initValue);
            masterMT.save();
        end

        function applyRemoveTableVariableFromMaster(obj, variableName)
        %applyRemoveTableVariableFromMaster Propagate removeTableVariable to master
        %
        %   Opens the master MetaTable, removes the variable, and saves. Called
        %   by removeTableVariable when obj is a dummy MetaTable.

            catalog = nansen.metadata.MetaTableCatalog();
            masterFilePath = catalog.getMasterFilePath(obj.MetaTableKey);
            masterMT = nansen.metadata.MetaTable.open(masterFilePath);
            masterMT.removeTableVariable(variableName);
            masterMT.save();
        end

        function invalidateMetaObjectCache(obj, objectIds)
        %invalidateMetaObjectCache Remove cached meta objects for given IDs

            objectIds = nansen.metadata.MetaTable.normalizeIdentifier(objectIds);
            if isempty(objectIds) || obj.MetaObjectCache.Count == 0
                return
            end

            % Delete handle objects so external references become invalid
            % instead of silently keeping stale row metadata alive.
            for i = 1:numel(objectIds)
                thisId = objectIds{i};
                if ~isKey(obj.MetaObjectCache, thisId); continue; end
                cachedObject = obj.MetaObjectCache(thisId);
                if isa(cachedObject, 'handle') && isvalid(cachedObject)
                    delete(cachedObject)
                end
                remove(obj.MetaObjectCache, thisId);
            end
        end

        function notifyEntryChanged(obj, rowInd, varName)
        %notifyEntryChanged Notify listeners that table entries changed

            if isequal(rowInd, ':')
                rowInd = 1:height(obj.entries);
            elseif islogical(rowInd)
                rowInd = find(rowInd);
            else
                rowInd = rowInd(:)';
            end

            columnIndex = obj.getColumnIndex(varName);
            newValue = table2cell(obj.entries(rowInd, columnIndex));

            evtData = nansen.metadata.event.MetaTableCellChangedEventData(...
                "RowIndex", rowInd, ...
                "ColumnIndex", columnIndex, ...
                "NewValue", newValue);
            obj.notify('TableEntryChanged', evtData)
        end

        function assignEntries(obj, rowInd, varName, newValue, options)
        %assignEntries Apply entry values and repair cached metaObjects

            arguments
                obj (1,1) nansen.metadata.MetaTable
                rowInd
                varName
                newValue
                options.RefreshCache (1,1) logical = true
                options.AllowColumnTypeChange (1,1) logical = false
            end

            rowInd = obj.normalizeRowIndices(rowInd);
            varName = char(varName);

            if options.RefreshCache
                editedIds = obj.getObjectId(obj.entries(rowInd, :));
            end

            cleanup = obj.beginEntriesUpdate(); %#ok<NASGU>
            
            if options.AllowColumnTypeChange && iscell(newValue)
                tempS = table2struct(obj.entries);
                [tempS(rowInd).(varName)] = deal(newValue{:});
                obj.entries = struct2table(tempS, 'AsArray', true);
            elseif options.AllowColumnTypeChange ...
                    && isequal(rowInd, 1:height(obj.entries))
                obj.entries.(varName) = newValue;
            
            elseif isa( obj.entries{rowInd, varName}, 'cell')
                % Make sure we don't insert nested/wrapped cells in table
                if nansen.util.cell.isWrapped(newValue)
                    newValue = nansen.util.cell.unWrap(newValue);
                elseif ~iscell(newValue) % Needs wrapping
                    newValue = {newValue};
                end
                obj.entries{rowInd, varName} = newValue;

            elseif isa( obj.entries{rowInd, varName}, 'string')
                obj.entries{rowInd, varName} = string(newValue);
            elseif isa(newValue, 'cell')
                obj.entries{rowInd, varName} = cat(1, newValue{:});
            else
                obj.entries{rowInd, varName} = newValue;
            end

            if strcmp(varName, obj.SchemaIdName)
                obj.MetaTableMembers = obj.entries.(obj.SchemaIdName);
            end

            clear cleanup
            obj.onEntriesChanged()

            if options.RefreshCache
                obj.refreshCacheOnPropertyChanged(editedIds, rowInd, varName)
            end
        end

        function rowInd = normalizeRowIndices(obj, rowInd)
        %normalizeRowIndices Resolve row index shorthands to numeric indices

            if isequal(rowInd, ':')
                rowInd = 1:height(obj.entries);
            elseif islogical(rowInd)
                rowInd = find(rowInd);
            else
                rowInd = rowInd(:)';
            end
        end

        function refreshCacheOnPropertyChanged(obj, objectIds, rowInd, varName)
        %refreshCacheOnPropertyChanged Refresh one property on cached rows

            objectIds = nansen.metadata.MetaTable.normalizeIdentifier(objectIds);
            rowInd = obj.normalizeRowIndices(rowInd);
            varName = char(varName);

            if isempty(objectIds) || obj.MetaObjectCache.Count == 0
                return
            end

            for i = 1:numel(objectIds)
                thisId = objectIds{i};
                if ~isKey(obj.MetaObjectCache, thisId); continue; end

                cachedObject = obj.MetaObjectCache(thisId);
                if ~obj.isRefreshableMetaObject(cachedObject)
                    obj.invalidateMetaObjectCache({thisId})
                    continue
                end

                try
                    newValue = obj.entries{rowInd(i), varName};
                    if isa(newValue, 'cell')
                        newValue = newValue{1};
                    end
                    cachedObject.refreshProperty(varName, newValue)
                catch ME
                    obj.warnMetaObjectRefreshFailed(thisId, varName, ME)
                    obj.invalidateMetaObjectCache({thisId})
                end
            end
        end

        function refreshCacheOnRowsChanged(obj, objectIds, rowInd)
        %refreshCacheOnRowsChanged Refresh full table rows in cached objects

            objectIds = nansen.metadata.MetaTable.normalizeIdentifier(objectIds);
            rowInd = obj.normalizeRowIndices(rowInd);

            for i = 1:numel(objectIds)
                thisId = objectIds{i};
                if ~isKey(obj.MetaObjectCache, thisId); continue; end

                cachedObject = obj.MetaObjectCache(thisId);
                if ~obj.isRefreshableMetaObject(cachedObject)
                    obj.invalidateMetaObjectCache({thisId})
                    continue
                end

                try
                    cachedObject.refreshFromTableRow(obj.entries(rowInd(i), :))
                catch ME
                    obj.warnMetaObjectRefreshFailed(thisId, "row", ME)
                    obj.invalidateMetaObjectCache({thisId})
                end
            end
        end

        function refreshCacheOnVariableAdded(obj, variableName)
        %refreshCacheOnVariableAdded Add/refresh property on cache

            if obj.MetaObjectCache.Count == 0; return; end
            cachedIds = keys(obj.MetaObjectCache);
            for i = 1:numel(cachedIds)
                rowInd = obj.getIndexById(cachedIds{i});
                if isempty(rowInd); continue; end
                obj.refreshCacheOnPropertyChanged(cachedIds(i), rowInd, variableName)
            end
        end

        function refreshCacheOnVariableRemoved(obj, variableName)
        %refreshCacheOnVariableRemoved Remove property from cache

            if obj.MetaObjectCache.Count == 0; return; end
            cachedIds = keys(obj.MetaObjectCache);  % snapshot before loop
            variableName = char(variableName);

            for i = 1:numel(cachedIds)
                thisId = cachedIds{i};
                if ~isKey(obj.MetaObjectCache, thisId); continue; end % may have been evicted

                cachedObject = obj.MetaObjectCache(thisId);
                if ~obj.isRefreshableMetaObject(cachedObject)
                    obj.invalidateMetaObjectCache({thisId})
                    continue
                end

                try
                    cachedObject.removeTableBackedProperty(variableName)
                catch ME
                    obj.warnMetaObjectRefreshFailed(thisId, variableName, ME)
                    obj.invalidateMetaObjectCache({thisId})
                end
            end
        end

        function tf = isRefreshableMetaObject(~, metaObject)
        %isRefreshableMetaObject True for MetadataEntity cache entries

            tf = isa(metaObject, 'nansen.metadata.abstract.MetadataEntity') ...
                && isvalid(metaObject);
        end

        function warnMetaObjectRefreshFailed(~, objectId, context, exception)
        %warnMetaObjectRefreshFailed Warn before falling back to deletion

            if iscell(objectId) && isscalar(objectId)
                objectId = objectId{1};
            end
            objectId = char(string(objectId));
            context = char(string(context));

            warning('NANSEN:MetaTable:MetaObjectRefreshFailed', ...
                ['Failed to refresh cached meta object "%s" for "%s". ', ...
                 'The cached object was deleted and will be rebuilt on ', ...
                 'the next request. Reason:\n%s'], ...
                objectId, context, exception.message)
        end

        function changeNotifications = getChangedEntryNotifications(~, oldEntries, newEntries, rowIndices)
        %getChangedEntryNotifications Find changed table cells by column

            variableNames = newEntries.Properties.VariableNames;
            changeNotifications = struct('RowIndex', {}, 'VariableName', {});

            for iColumn = 1:numel(variableNames)
                changedRows = false(1, height(newEntries));
                for iRow = 1:height(newEntries)
                    changedRows(iRow) = ~isequaln( ...
                        oldEntries(iRow, iColumn), newEntries(iRow, iColumn));
                end

                if any(changedRows)
                    changeNotifications(end+1).RowIndex = rowIndices(changedRows); %#ok<AGROW>
                    changeNotifications(end).VariableName = variableNames{iColumn};
                end
            end
        end
    end

    methods
        function wasMerged = mergeEntries(obj, sourceEntries, sourceMembers)
        %mergeEntries Update or append entries from another MetaTable payload

            sourceMembers = nansen.metadata.MetaTable.normalizeIdentifier(sourceMembers);
            wasMerged = false;
            didAppendEntries = false;
            changedEntryNotifications = struct('RowIndex', {}, 'VariableName', {});

            [~, targetIdx, sourceIdx] = intersect(obj.MetaTableMembers, sourceMembers);
            updatedEntries = sourceEntries(sourceIdx, :);
            targetEntries = obj.entries(targetIdx, :);
            updatedEntryIds = {};

            cleanup = obj.beginEntriesUpdate(); %#ok<NASGU>
            if ~isequaln(targetEntries, updatedEntries)
                changedEntryNotifications = obj.getChangedEntryNotifications(targetEntries, updatedEntries, targetIdx);
                updatedEntryIds = obj.getObjectId(targetEntries);
                obj.entries(targetIdx, :) = updatedEntries;
                wasMerged = true;
            end

            [~, sourceIdx] = setdiff(sourceMembers, obj.MetaTableMembers);
            if ~isempty(sourceIdx)
                obj.entries(end+1:end+numel(sourceIdx), :) = sourceEntries(sourceIdx, :);
                wasMerged = true;
                didAppendEntries = true;
            end

            if wasMerged
                obj.MetaTableMembers = obj.entries.(obj.SchemaIdName);
            end
            clear cleanup

            if wasMerged
                obj.onEntriesChanged()
            end

            if ~isempty(updatedEntryIds)
                obj.refreshCacheOnRowsChanged(updatedEntryIds, targetIdx)
            end

            for i = 1:numel(changedEntryNotifications)
                obj.notifyEntryChanged( ...
                    changedEntryNotifications(i).RowIndex, ...
                    changedEntryNotifications(i).VariableName)
            end

            if didAppendEntries
                obj.notify('EntryAdded')
            end
        end

        % Remove entry/entries from MetaTable
        function removeEntries(obj, listOfEntryIds)

            idName = obj.SchemaIdName;

            if isa(listOfEntryIds, 'cell')
                IND = ismember(obj.entries.(idName), listOfEntryIds);

            elseif isa(listOfEntryIds, 'numeric')
                IND = listOfEntryIds;

            elseif isa(listOfEntryIds, 'char')
                IND = strcmp(obj.entries.(idName), listOfEntryIds);
            end

            idsToRemove = obj.getObjectId(obj.entries(IND, :));
            obj.invalidateMetaObjectCache(idsToRemove)

            cleanup = obj.beginEntriesUpdate(); %#ok<NASGU>
            obj.entries(IND, :) = [];
            obj.MetaTableMembers = obj.entries.(obj.SchemaIdName);

            clear cleanup
            obj.onEntriesChanged()
            obj.notify('EntryRemoved')
        end

        function onEntriesChanged(obj)
            if obj.IsUpdatingEntries
                return
            end
            obj.IsModified = true;
        end

        function sort(obj)
        %sort Sort entries by schema identifier
        %
        %   Note: This method reorders entries and does not emit a
        %   table-change event. Callers that maintain views should refresh
        %   them after sorting.

            if ~isempty(obj.entries)
                cleanup = obj.beginEntriesUpdate(); %#ok<NASGU>
                [~, ind] = sort(obj.entries.(obj.SchemaIdName));
                obj.entries = obj.entries(ind, :);
                obj.MetaTableMembers = obj.entries.(obj.SchemaIdName);
                clear cleanup
                obj.onEntriesChanged()
            end
        end

        % Get names of all (dummy) MetaTables connected to the current master
        function names = getAssociatedMetaTables(obj, mode)
        %getAssociatedMetaTables Get associated MetaTables
        %
        %   names = getAssociatedMetaTables(obj, mode) returns names of
        %   MetaTables that are associated to the current MetaTable given
        %   the mode keyword. mode is either 'same_master' or 'same_class'
        %   for MetaTables sharing the same master or the same schema class
        %   respectively.
        %
        %   Useful for listing names of associated metatables in guis etc.

            MT = nansen.metadata.MetaTableCatalog.quickload();
            if isempty(MT); names = ''; return; end

            if nargin < 2 || isempty(mode)
                mode = 'same_master'; % Alt: 'same_class' | 'all'
            end

            switch mode
                case 'same_master'
                    currentKey = obj.MetaTableKey;

                    % Pick out rows with matching key
                    rows = strcmp(MT.MetaTableKey, currentKey);

                case 'same_class'
                    rows = strcmp(MT.MetaTableClass, obj.MetaTableClass);

                case 'all'
                    rows = 1:size(MT, 1);
            end

            MT = MT(rows, :);

            names = MT.MetaTableName;

            % Add master to name for master MetaTable
            names(MT.IsMaster) = strcat(names(MT.IsMaster), ' (master)');
            names(MT.IsDefault) = strcat(names(MT.IsDefault), ' (default)');

            % Sort names alphabetically..
            names(~MT.IsMaster) = sort(names(~MT.IsMaster));
        end

        function wasUpdated = updateTableVariable(obj, variableName, tableRowIndices, updateFunction, options)
            arguments
                obj (1,1) nansen.metadata.MetaTable
                variableName (1,1) string
                tableRowIndices (1,:) double {mustBeInteger} = 1:height(obj.entries) % Default: update all
                updateFunction function_handle = function_handle.empty()
                options.ProgressMonitor = [] % Todo: waitbar class?
                options.MessageDisplay = [] % Constrain to message display
            end

            wasUpdated = false(1, numel(tableRowIndices));
            hasWarned = false;
            defaultValue = updateFunction();

            % Character vectors should be in a scalar cell
            if nansen.metadata.utility.isUnassignedCharValue(defaultValue)
                expectedDataType = 'character vector or a scalar cell containing a character vector';
            else
                expectedDataType = class(defaultValue);
            end

            metaObjects = obj.getMetaObjects(tableRowIndices); % Todo: Do we need to pass DataLocationModel/VariableModel here?

            warnState = warning('backtrace', 'off');
            warningCleanup = onCleanup(@() warning(warnState));

            numItems = numel(metaObjects);
            updatedValues = cell(numItems, 1);

            for iItem = 1:numItems
                try % Todo: Use error handling here. What if some conditions can not be met...
                    newValue = updateFunction(metaObjects(iItem));

                    if isa(newValue, 'nansen.metadata.abstract.TableVariable')
                        % Need to extract data value if the newValue is a
                        % TableVariable object
                        if isequal(newValue.Value, newValue.DEFAULT_VALUE)
                            continue % Skip
                        else
                            newValue = newValue.Value; % Unpack value from class object
                        end
                    end

                    [isValid, newValue] = ...
                        nansen.metadata.tablevar.validateVariableValue(...
                            defaultValue, newValue);

                    if isValid
                        wasUpdated(iItem) = true;
                        updatedValues{iItem} = newValue;
                    else
                        if ~hasWarned
                            warningMessage = sprintf('The table variable function returned something unexpected.\nPlease make sure that the table variable function for "%s" returns a %s.', variableName, expectedDataType);
                            if ~isempty(options.MessageDisplay)
                                options.MessageDisplay.warn(warningMessage, 'Title', 'Update failed')
                            end
                            hasWarned = true;
                            % Todo: consider to throw this as error after
                            % processing all items. Make sure current
                            % callers can handle error
                            % ME = MException('Nansen:TableVar:WrongType', warningMessage);
                        end
                    end
                catch ME
                    warning(ME.identifier, ...
                        'Failed to update variable "%s". Reason:\n%s\n', ...
                        variableName, ME.message)
                end

                if ~isempty(options.ProgressMonitor)
                    waitbar(iItem/numItems, options.ProgressMonitor)
                end
            end

            % Update values in the metatable..
            if any(wasUpdated) % Only update if any values actually got updated
                updatedRowIndices = tableRowIndices(wasUpdated);
                updatedValues = updatedValues(wasUpdated);
                obj.editEntries(updatedRowIndices, variableName, updatedValues);
            end
        end
    end

    methods % MetaObject caching methods
        function metaObject = getMetaObjectById(obj, identifier)
            rowInd = obj.getIndexById(identifier);
            metaObject = obj.getMetaObjects(rowInd);
        end

        function [metaObjects, status] = getMetaObjects(obj, rowIndices, ...
                objectPropertyName, objectPropertyValue, options)
        % getMetaObjects - Get metadata objects for a set of table rows
        %
        %   Inputs:
        %     - obj - instance of this MetaTable
        %     - tableEntries - a collection of table rows
        %     - options (name-value pairs)
        %         - UseCache - (logical) - flag determining if objects can be
        %                                  retrieved from a cache
        %     - objectNameValueArgs (name-value pairs)
        %
        %   Outputs:
        %       metaObjects - An array of metadata objects
        %       status - A logical vector indicating if a valid object was
        %           returned for each row. True when an object was obtained
        %           (from cache or newly constructed); false when construction
        %           failed. Same length as tableEntries.

            arguments
                obj (1,1) nansen.metadata.MetaTable
                rowIndices (1,:) {mustBeA(rowIndices, ["logical", "double"])}
            end
            arguments (Repeating)
                objectPropertyName string
                objectPropertyValue
            end
            arguments
                options.UseCache (1,1) logical = true
                options.Waitbar = []
            end

            tableEntries = obj.entries(rowIndices, :);
            propertyArgs = cat(1, objectPropertyName, objectPropertyValue);

            if isempty(tableEntries) || ~options.UseCache
                [metaObjects, status] = obj.createMetaObjects(tableEntries, propertyArgs{:}, 'Waitbar', options.Waitbar);
            else
                % Determine which requested rows are already in the cache.
                % Perform lazy eviction: a cached handle that is no longer
                % valid is removed from the Map on first encounter.
                allIdentifiers = obj.getObjectId(tableEntries);
                allIdentifiers = nansen.metadata.MetaTable.normalizeIdentifier(allIdentifiers);
                
                numIdentifiers = numel(allIdentifiers);
                isAlreadyCached = false(1, numIdentifiers);

                for i = 1:numIdentifiers
                    currentId = allIdentifiers{i};
                    if isKey(obj.MetaObjectCache, currentId)
                        cachedObject = obj.MetaObjectCache(currentId);
                        if isa(cachedObject, 'handle') && ~isvalid(cachedObject)
                            remove(obj.MetaObjectCache, currentId);  % lazy eviction
                        else
                            isAlreadyCached(i) = true;
                        end
                    end
                end

                % Build new meta objects for uncached rows
                [metaObjectsNew, statusNew] = obj.createMetaObjects( ...
                    tableEntries(~isAlreadyCached, :), propertyArgs{:}, ...
                    'Waitbar', options.Waitbar);

                % Store new objects in the cache
                idsNew = allIdentifiers(~isAlreadyCached);
                for i = 1:numel(idsNew)
                    obj.MetaObjectCache(idsNew{i}) = metaObjectsNew(i);
                end

                % Assemble outputs in the requested row order
                if ~any(isAlreadyCached)
                    metaObjects = metaObjectsNew;
                    status = statusNew;
                elseif all(isAlreadyCached)
                    cachedCell = values(obj.MetaObjectCache, allIdentifiers);
                    metaObjects = [cachedCell{:}];
                    status = true(1, numIdentifiers);
                else
                    cachedIndices = find(isAlreadyCached);
                    cachedCell = values(obj.MetaObjectCache, allIdentifiers(isAlreadyCached));
                    metaObjectsCached = [cachedCell{:}];
                    metaObjects = utility.insertIntoArray(metaObjectsNew, metaObjectsCached, cachedIndices, 2);
                    status = utility.insertIntoArray(statusNew, true(1, sum(isAlreadyCached)), cachedIndices, 2);
                end
            end

            if nargout == 1
                clear status
            end
        end

        function resetMetaObjectCache(obj)
        %resetMetaObjectCache Delete all meta objects from the cache
            cachedObjects = values(obj.MetaObjectCache);
            for i = 1:numel(cachedObjects)
                thisObject = cachedObjects{i};
                if isa(thisObject, 'handle') && isvalid(thisObject)
                    delete(thisObject)
                end
            end
            obj.MetaObjectCache = containers.Map('KeyType', 'char', 'ValueType', 'any');
        end
    end

    methods (Access = private) % CSV copy

        function tf = isCsvCopyEnabled(obj)
        %isCsvCopyEnabled Whether the table's project asks for a CSV copy
        %
        %   The preference belongs to a project, and a table can be saved
        %   while another project is current, so only a table in the folder
        %   of the current project uses the current project's preference.
            tf = false;
            try
                project = nansen.getCurrentProject();
            catch exception
                % Without a user session there is no project to ask
                if strcmp(exception.identifier, 'NANSEN:NoActiveUserSession')
                    return
                end
                rethrow(exception)
            end
            % The separator keeps a sibling folder whose name starts with the
            % project folder's name from counting as the project folder.
            % fullfile gives the project folder the form of the table's
            % path, which fullfile built: one separator between folders,
            % and the separator of the platform.
            if isempty(project) || ...
                    ~startsWith(string(obj.filepath), fullfile(project.FolderPath, filesep))
                return
            end

            try
                preferences = project.Preferences;
            catch cause
                % The cause can be a message from jsondecode, which names no file
                configFilePath = fullfile(project.FolderPath, project.PROJECT_CONFIG_FILENAME);
                exception = MException('NANSEN:MetaTable:ProjectPreferencesNotRead', ...
                    'The preferences of the project could not be read from "%s": %s', ...
                    configFilePath, cause.message);
                throw(addCause(exception, cause))
            end
            tf = isfield(preferences, 'WriteMetaTableCsvCopies') ...
                && preferences.WriteMetaTableCsvCopies;
        end

        function csvFilePath = csvCopyFilePath(obj)
        %csvCopyFilePath Path of the table's CSV copy, next to its .mat file
            [folderPath, fileName] = fileparts(obj.filepath);
            csvFilePath = fullfile(folderPath, fileName + ".csv");
        end
    end

    methods (Access = protected) % Data location column

        function tableEntries = reduceDataLocationColumn(obj, tableEntries)
        %reduceDataLocationColumn Drop the machine specific data location fields
        %
        %   A metatable records where a session's data is as the uuid of
        %   the data location, the uid of its root path, and the subfolders
        %   below that root. The absolute root path, and the name, type,
        %   root index and disk name that go with it, are properties of the
        %   data location model on the computer that opens the table. They
        %   are rebuilt when the table is read, so storing them would tie
        %   the file to the computer that wrote it.
            tableEntries = obj.applyToDataLocationColumn(tableEntries, ...
                @nansen.config.dloc.DataLocationModel.reduceDataLocationInfo);
        end

        function tableEntries = expandDataLocationColumn(obj, tableEntries)
        %expandDataLocationColumn Rebuild data location paths for this computer
        %
        %   Fills in the fields that reduceDataLocationColumn removed,
        %   using the data location model of the current project. When
        %   there is no project to ask, the fields stay absent and are
        %   filled in later, when a session object is made from a row.

            % Building the model saves its file, so a table without a data
            % location column, such as a subject table, does not ask for it.
            if isempty(tableEntries) || ...
                    ~ismember('DataLocation', tableEntries.Properties.VariableNames)
                return
            end

            dataLocationModel = obj.getDataLocationModel();
            if isempty(dataLocationModel)
                return
            end

            tableEntries = obj.applyToDataLocationColumn(tableEntries, ...
                @(value) dataLocationModel.expandDataLocationInfo(value));
        end

        function dataLocationModel = getDataLocationModel(~)
        %getDataLocationModel Data location model of the current project
        %
        %   Empty when no project is active, or when no user session is
        %   active, for example in a parallel worker. As elsewhere in the
        %   table variables, this assumes the table being opened belongs to
        %   the current project.

            try
                dataLocationModel = nansen.DataLocationModel();
            catch ME
                if ~strcmp(ME.identifier, 'NANSEN:NoActiveUserSession')
                    rethrow(ME)
                end
                dataLocationModel = [];
            end
        end

        function tableEntries = applyToDataLocationColumn(~, tableEntries, fcn)
        %applyToDataLocationColumn Apply a function to each entry's data location struct
        %
        %   The column holds either a cell with one struct array per entry
        %   or a struct array with one row per entry. Only structs carrying
        %   a Uuid are touched. Entries written before data locations had a
        %   uuid store a struct keyed by data location name; those are left
        %   for the legacy handling in the DataLocation table variable.
            if isempty(tableEntries) || ...
                    ~ismember('DataLocation', tableEntries.Properties.VariableNames)
                return
            end

            columnValues = tableEntries.DataLocation;

            if iscell(columnValues)
                columnValues = cellfun(@(value) applyIfDataLocationStruct(fcn, value), ...
                    columnValues, 'UniformOutput', false);
            else
                columnValues = applyIfDataLocationStruct(fcn, columnValues);
            end

            tableEntries.DataLocation = columnValues;
        end
    end

    methods (Access = protected)
        function S = toFileStruct(obj)
        %toFileStruct Serialize MetaTable state to struct for saving
            S = obj.toStruct('metatable_file');
        end

        function fromFileStruct(obj, S)
        %fromFileStruct Restore MetaTable state from loaded struct
            if ~isfield(S, 'MetaTableClass')
                [~, fileName] = fileparts(obj.filepath);
                error('NANSEN:MetaTable:InvalidFileType', ...
                    'The file "%s" does not contain a MetaTable', fileName)
            end
            obj.fromStruct(S);
        end

        function S = processFileStruct(obj, S)
        %processFileStruct Synchronize to master, then reduce data locations, before saving

            % The master holds expanded entries in memory and compares the
            % incoming entries against them to decide what changed, so it
            % receives them expanded. Reducing happens after, for this
            % table's own file; the master reduces when it writes its own.
            if ~obj.IsMaster && ~isempty(S.MetaTableEntries)
                catalog = nansen.metadata.MetaTableCatalog();
                catalog.synchronizeToMaster(obj, S)
                S.MetaTableEntries = S.MetaTableEntries([], :);
            end

            S.MetaTableEntries = obj.reduceDataLocationColumn(S.MetaTableEntries);
        end

        function onAfterLoad(obj)
        %onAfterLoad Synchronize from master after loading (if dummy)
            if ~obj.IsMaster
                catalog = nansen.metadata.MetaTableCatalog();
                catalog.synchronizeFromMaster(obj)
            end

            % Check that members and entries correspond
            if ~isempty(obj.members)
                if ~isequal(obj.members, obj.entries.(obj.SchemaIdName))
                    warning(['MetaTable is corrupted. Fixed during loading, ' ...
                        'but you should investigate.'])
                    obj.MetaTableMembers = obj.entries.(obj.SchemaIdName);
                end
            end
        end
    end

    methods (Access = private)
        function itemConstructor = getItemConstructor(obj)
        % getItemConstructor - Get function handle for item constructor
            if isempty(obj.ItemClassName)
                itemConstructor = str2func(obj.MetaTableClass);
            else
                itemConstructor = str2func(obj.ItemClassName);
            end
        end

        function appendTableRows(obj, newTableRows, options)
        %appendTableRows Append table rows to MetaTable with duplicate checking
        %
        %   This is a private helper method that consolidates the common
        %   logic for appending new table rows. It handles:
        %     - Duplicate detection and removal
        %     - Table concatenation with error handling
        %     - Member list updates with ID normalization
        %     - Master MetaTable synchronization (for dummy MetaTables)
        %     - Sorting by ID
        %
        %   This method is called by both addEntries and addTable.

            arguments
                obj (1,1) nansen.metadata.MetaTable
                newTableRows
                options.AutoUpdateValues (1,1) logical = true
            end

            if isempty(newTableRows)
                return
            end

            schemaIdName = obj.SchemaIdName;

            % Get new entry IDs and normalize them
            newEntryIds = newTableRows.(schemaIdName);
            newEntryIds = nansen.metadata.MetaTable.normalizeIdentifier(newEntryIds);

            % Get existing member IDs and normalize them
            existingIds = nansen.metadata.MetaTable.normalizeIdentifier(obj.MetaTableMembers);

            % Find duplicates
            [~, iA] = intersect(newEntryIds, existingIds, 'stable');

            if ~isempty(iA)
                % Skip entries that are already present in the MetaTable
                newTableRows(iA, :) = [];
                newEntryIds(iA) = [];
            end

            if isempty(newEntryIds)
                return; % Nothing to add
            end

            % Temporarily create a new MetaTable and add missing table
            % variables
            tempMetaTable = nansen.metadata.MetaTable.newLike(newTableRows, obj);
            nansen.getCurrentProject().synchronizeMetaTableVariables(tempMetaTable, ...
                "AutoUpdateValues", options.AutoUpdateValues);

            cleanup = obj.beginEntriesUpdate(); %#ok<NASGU>

            % Concatenate tables
            try
                % Try direct concatenation
                obj.entries = [obj.entries; tempMetaTable.entries];
            catch
                % Fallback: convert to struct, concatenate, then back to table
                obj.entries = struct2table([table2struct(obj.entries); ...
                                            table2struct(tempMetaTable.entries)]);
            end

            % Update member list
            obj.MetaTableMembers = obj.entries.(schemaIdName);

            % Synchronize from master if this is a dummy MetaTable
            if ~obj.IsMaster
                catalog = nansen.metadata.MetaTableCatalog();
                catalog.synchronizeFromMaster(obj)
            end

            % Sort entries by ID
            obj.sort()

            clear cleanup
            obj.onEntriesChanged()
            obj.notify('EntryAdded')
        end

        function [metaObjects, status] = createMetaObjects(obj, tableEntries, ...
                objectPropertyName, objectPropertyValue, options)
        % createMetaObjects - Create new meta objects from table entries

            arguments
                obj (1,1) nansen.metadata.MetaTable
                tableEntries
            end
            arguments (Repeating)
                objectPropertyName string
                objectPropertyValue
            end
            arguments
                options.Waitbar = []
            end

            % Relevant for meta objects that have datalocations:
            if any(strcmp(tableEntries.Properties.VariableNames, 'DataLocation'))
                % Filter out DataLocationModel and VariableModel from
                % property args
                propertyArgs = obj.filterMetaObjectPropertyArgs(...
                    objectPropertyName, objectPropertyValue, ...
                    ["DataLocationModel", "VariableModel"]);
            else
                propertyArgs = {};
            end

            try
                itemConstructor = obj.getItemConstructor();
            catch
                itemConstructor = @table2struct;
            end

            % Initialize output
            status = false(1, height(tableEntries));

            if isempty(tableEntries)
                try
                    metaObjects = itemConstructor().empty;
                catch
                    % Todo: Error handling ! Important

                    metaObjects = [];
                end
                return;
            end

            % Create items one by one
            numItems = height(tableEntries);
            metaObjects = cell(1, numItems);
            status = false(1, numItems);

            for i = 1:numItems
                if ~isempty(options.Waitbar)
                    value = i/numItems;
                    nansen.MessageDisplay.updateProgress(options.Waitbar, value)
                end
                try
                    metaObjects{i} = itemConstructor(tableEntries(i,:), propertyArgs{:});
                    status(i) = true;
                catch ME
                    fprintf('Could not create meta object. Reason:\n%s\n', ME.message)
                    continue
                end
                try
                    % Value-sync listeners apply to any live meta object,
                    % whether or not it is cached. 
                    addlistener(metaObjects{i}, 'PropertyChanged', @obj.onMetaObjectPropertyChanged);
                    obj.addObservablePropertyListeners(metaObjects{i});
                catch MEForListener
                    if isa(metaObjects{i}, 'nansen.metadata.abstract.MetadataEntity')
                        warning(MEForListener.identifier, ...
                            'Failed to add listener to meta object. Reason:\n%s\n', ...
                            MEForListener.message)
                    end
                    % Todo: Either throw warning or implement interface for
                    % easily implementing PropertyChanged on any table
                    % class..
                end
            end

            try
                metaObjects = [metaObjects{:}];
            catch
                % Pass for now. Todo: Error, warning or handle some way?
            end

            if nargout == 1
                clear status
            end
        end

        function ids = getObjectId(obj, object)
            idName = obj.SchemaIdName;
            if isa(object, 'table')
                ids = object.(idName);
            else
                ids = {object.(idName)};
            end

            ids = nansen.metadata.MetaTable.normalizeIdentifier(ids);
        end

        function cleanup = beginEntriesUpdate(obj)
        %beginEntriesUpdate Batch internal entry mutations into one change
            wasUpdating = obj.IsUpdatingEntries;
            obj.IsUpdatingEntries = true;
            cleanup = onCleanup(@() obj.restoreEntriesUpdate(wasUpdating));
        end

        function restoreEntriesUpdate(obj, wasUpdating)
            if isvalid(obj)
                obj.IsUpdatingEntries = wasUpdating;
            end
        end

        function addObservablePropertyListeners(obj, metaObject)
        %addObservablePropertyListeners Listen to table-backed properties

            mc = metaclass(metaObject);
            propList = mc.PropertyList;

            for iProp = 1:numel(propList)
                prop = propList(iProp);
                if ~prop.SetObservable || prop.Constant || prop.Dependent
                    continue
                end
                if ~obj.isVariable(prop.Name)
                    continue
                end

                propertyName = prop.Name;
                addlistener(metaObject, propertyName, 'PostSet', ...
                    @(~, evt) obj.onMetaObjectObservablePropertySet(evt, propertyName));
            end
        end

        function onMetaObjectPropertyChanged(obj, src, evt)
        % onMetaObjectPropertyChanged - Callback to handle value change of meta object
            obj.updateEntryFromMetaObjectProperty(src, evt.Property, evt.NewValue)
        end

        function onMetaObjectObservablePropertySet(obj, evt, propertyName)
        %onMetaObjectObservablePropertySet Handle MATLAB property PostSet
            src = evt.AffectedObject;
            newValue = src.(propertyName);
            obj.updateEntryFromMetaObjectProperty(src, propertyName, newValue)
        end

        function updateEntryFromMetaObjectProperty(obj, src, propertyName, newValue)
        %updateEntryFromMetaObjectProperty Apply object property changes

            if ~isvalid(src) || ~obj.isVariable(propertyName)
                return
            end

            objectID = obj.getObjectId(src); % sessionID / itemID
            metaTableEntryIdx = find(strcmp(obj.members, objectID));
            if isempty(metaTableEntryIdx)
                return
            end

            if numel(metaTableEntryIdx) > 1
                objectIDForDisplay = objectID;
                if iscell(objectIDForDisplay) && isscalar(objectIDForDisplay)
                    objectIDForDisplay = objectIDForDisplay{1};
                end
                error('NANSEN:MetaTable:DuplicateEntries', ...
                    'Multiple entries have the ID "%s"', objectIDForDisplay)
            end

            currentValue = obj.entries{metaTableEntryIdx, propertyName};
            if iscell(currentValue) && isscalar(currentValue)
                currentValue = currentValue{1};
            end

            valueForComparison = newValue;
            if iscell(valueForComparison) && isscalar(valueForComparison)
                valueForComparison = valueForComparison{1};
            end

            % A table opened without a data location model keeps its data
            % locations in the stored form, without the fields that a
            % session object derives. A struct column must keep one set of
            % fields, so the session's value is reduced to that form.
            if strcmp(propertyName, 'DataLocation') && isstruct(currentValue) ...
                    && isstruct(valueForComparison) && ~isfield(currentValue, 'RootPath') ...
                    && isfield(valueForComparison, 'RootPath')
                reduceInfo = @nansen.config.dloc.DataLocationModel.reduceDataLocationInfo;
                valueForComparison = reduceInfo(valueForComparison);
                newValue = valueForComparison;
            end

            if isequaln(currentValue, valueForComparison)
                return
            end

            if isa(newValue, 'struct')
                newValue = {newValue};
            end

            % The edit originates from the live metaObject (src), so its
            % cached entry is already current. Refreshing here would only
            % repeat the property assignment that just happened.
            obj.editEntries(metaTableEntryIdx, propertyName, newValue, ...
                RefreshCache=false)
        end
    end

    methods (Hidden)
        function reloadFromDisk(obj)
        %reloadFromDisk Refresh this clean handle from its file

            if ~obj.isClean()
                error('NANSEN:MetaTable:CannotReloadDirtyTable', ...
                    ['Cannot reload "%s" from disk because the in-memory ', ...
                     'table has unsaved changes.'], obj.filepath)
            end

            obj.load();
            notify(obj, 'TableReloadedFromDisk')
        end

        function removeDuplicates(obj)
        %removeDuplicates Remove duplicate entries by schema identifier
        %
        %   Note: This hidden maintenance method can remove and reorder
        %   entries and does not emit table-change events.

            varName = obj.SchemaIdName;
            ids = obj.entries.(varName);
            [~, iA] = unique(ids);
            obj.entries = obj.entries(iA,:);
            obj.MetaTableMembers = obj.entries.(varName);
            obj.sort()
            if ~isempty(obj.filepath)
                obj.save()
            end
        end
    end

    methods (Static)
        function metaTable = newLike(entries, metaTable)
            arguments
                entries table
                metaTable (1,1) nansen.metadata.MetaTable
            end

            metaTable = nansen.metadata.MetaTable(entries, ...
                "ItemClassName", metaTable.ItemClassName, ...
                "MetaTableClass", metaTable.MetaTableClass, ...
                "MetaTableIdVarname", metaTable.MetaTableIdVarname);
        end

        function metaTable = new(varargin)
        %NEW Create a new MetaTable
        %
        %   Input can be one of the following
        %       - An instance or an array of a metadata schema to create
        %         the new MetaTable based on objects.
        %
        %       - A keyword ('master' or 'dummy') to create a blank
        %         MetaTable

            if numel(varargin) > 1
                nvPairs = varargin(2:end);
            else
                nvPairs = {};
            end
            metaTable = nansen.metadata.MetaTable(nvPairs{:});

            if isempty(varargin) || isempty(varargin{1})
                return

            % If entries are provided, add them to MetaTable:
            elseif isa(varargin{1}, 'nansen.metadata.abstract.MetadataEntity')
                metaTable.addEntries(varargin{1})

            elseif isa(varargin{1}, 'table')
                metaTable.addTable(varargin{1})

            % If keyword is provided, use this:
            elseif any( strcmp(varargin{1}, {'master', 'dummy'} ) )
                throw(nansen.common.exception.NotImplemented("New MetaTable from keywords."))
            end
        end

        function metaTable = open(nameOrFilepath)
        % open - Open a MetaTable from a specified file or name
        %
        % Syntax:
        %   metaTable = nansen.metadata.MetaTable.open(nameOrFilepath) Opens
        %   a MetaTable using the given name or file path.
        %
        % Input Arguments:
        %   nameOrFilepath (string) - The name or file path of the MetaTable
        %   to open.
        %
        % Output Arguments:
        %   metaTable - An instance of the MetaTable class containing the
        %   loaded data.
        %
            arguments
                nameOrFilepath (1,1) string {mustBeNonzeroLengthText}
            end

            if isfile(nameOrFilepath)
                filePath = nameOrFilepath;
            else
                filePath = nansen.metadata.MetaTable.resolveNameToFilepath(nameOrFilepath);
            end

            cache = nansen.metadata.MetaTableCache.instance();
            metaTable = cache.get(filePath);
            if ~isempty(metaTable)
                if metaTable.isClean() && ~metaTable.IsMaster
                    metaTable.reloadFromDisk()
                    return
                elseif metaTable.isLatestVersion()
                    return
                elseif metaTable.isClean()
                    metaTable.reloadFromDisk()
                    return
                else
                    return
                end
            end

            filePath = nansen.metadata.MetaTableCache.canonicalizeFilePath(filePath);
            metaTable = nansen.metadata.MetaTable();
            metaTable.filepath = filePath;
            metaTable.load();
            cache.add(filePath, metaTable)
        end

        function filename = createFileName(S)
        %CREATEFILENAME Create filename (add extension) for metatable file
        %
        %   This method is static because the expected input is a
        %   MetaTableCatalog entry (which is a struct)

            filename = matlab.lang.makeValidName(S.MetaTableName);
            filename = utility.string.camel2snake(filename);

            if S.IsMaster
                nameExtension = 'master_metatable';
            else
                nameExtension = 'dummy_metatable';
            end

            filename = sprintf('%s_%s.mat', filename, nameExtension);
        end
    end

    methods (Static, Hidden) % Hidden instead of private to allow testing
        function normalizedIds = normalizeIdentifier(ids)
        %normalizeIdentifier Normalize identifiers to string cell array
        %
        %   normalizedIds = normalizeIdentifier(ids) converts any type of
        %   identifier (numeric, char, string, cell array) to a cell array
        %   of character vectors for consistent comparison and storage.
        %
        %   Inputs:
        %       ids - Identifiers in various formats:
        %             - Numeric scalar or vector
        %             - Character vector
        %             - String scalar or vector
        %             - Cell array of any of the above
        %
        %   Outputs:
        %       normalizedIds - Cell array of character vectors

        % Todo: Future: Represent ids as string arrays

            if isempty(ids)
                normalizedIds = {};
                return
            end

            % Handle numeric inputs
            if isnumeric(ids)
                normalizedIds = arrayfun(@(x) num2str(x), ids, 'UniformOutput', false);
                return
            end

            % Handle string inputs
            if isstring(ids)
                normalizedIds = cellstr(ids);
                return
            end

            % Handle character vector
            if ischar(ids) && isrow(ids)
                normalizedIds = {ids};
                return
            end

            % Handle cell array inputs
            if iscell(ids)
                % Check if cells contain numeric values
                if ~isempty(ids) && isnumeric(ids{1})
                    normalizedIds = cellfun(@num2str, ids, 'UniformOutput', false);
                % Check if cells contain strings
                elseif ~isempty(ids) && isstring(ids{1})
                    normalizedIds = cellfun(@char, ids, 'UniformOutput', false);
                else
                    % Already character cells
                    normalizedIds = ids;
                end
                return
            end

            % Fallback: convert to string
            normalizedIds = {char(string(ids))};
        end

        function propertyArgs = filterMetaObjectPropertyArgs( ...
                objectPropertyName, objectPropertyValue, keepNames)

            arguments
                objectPropertyName (1,:) string
                objectPropertyValue (1,:) cell
                keepNames (1,:) string
            end

            objectPropertyName = string(objectPropertyName);

            [keepNames, keepIndex] = intersect(objectPropertyName, keepNames, 'stable');
            keepValues = objectPropertyValue(keepIndex);

            propertyArgs = cat(1, cellstr(keepNames), keepValues);
        end

        function filePath = resolveNameToFilepath(inputName)
        %resolveNameToFilepath Resolve a MetaTable name to its filepath
        %
        %   Used by MetaTable.open() when the input is a name rather than
        %   a file path.

            catalogFilePath = nansen.metadata.MetaTableCatalog.getFilePath();
            MT = nansen.metadata.MetaTableCatalog.quickload(catalogFilePath);

            if isempty(MT)
                error("NANSEN:MetaTable:MetaTableNotFound", ...
                    'No MetaTable found matching the given name ("%s")', inputName)
            end

            candidateIdx = find(strcmpi(MT.MetaTableName, inputName));
            if isempty(candidateIdx)
                candidateIdx = find(strcmpi(MT.MetaTableClass, inputName));
            end
            if isempty(candidateIdx)
                candidateIdx = find(contains(MT.MetaTableName, inputName, 'IgnoreCase', true));
            end
            if isempty(candidateIdx)
                candidateIdx = find(contains(MT.MetaTableClass, inputName, 'IgnoreCase', true));
            end

            if isempty(candidateIdx)
                error("NANSEN:MetaTable:MetaTableNotFound", ...
                    'No MetaTable found matching the given name ("%s")', inputName)
            end

            if numel(candidateIdx) > 1
                defaultIdx = candidateIdx(MT.IsDefault(candidateIdx));
                masterIdx = candidateIdx(MT.IsMaster(candidateIdx));

                if isscalar(defaultIdx)
                    candidateIdx = defaultIdx;
                elseif isscalar(masterIdx)
                    candidateIdx = masterIdx;
                else
                    error("NANSEN:MetaTable:AmbiguousMetaTableName", ...
                        ['Multiple MetaTables match "%s". Use an exact ', ...
                         'MetaTableName or MetaTableClass to disambiguate.'], inputName)
                end
            end

            catalogFolder = fileparts(catalogFilePath);
            entry = MT(candidateIdx, :);
            filePath = fullfile(catalogFolder, entry.FileName{1});
        end
    end
end

function value = applyIfDataLocationStruct(fcn, value)
%applyIfDataLocationStruct Apply fcn to a data location struct, pass anything else through
    if ~isstruct(value) || isempty(value) || ~isfield(value, 'Uuid'); return; end

    value = fcn(value);
end

function csvTable = tableForCsv(entries)
%tableForCsv The columns of a metatable that a CSV file can hold
%   Columns of text, numbers, logical values and dates are kept. The
%   DataLocation column becomes one text column per data location with the
%   path of each row's folder or file there. Other columns are left out.
    arguments
        entries table
    end

    csvTable = table('Size', [height(entries), 0]);
    for variableName = string(entries.Properties.VariableNames)
        values = entries.(variableName);
        if variableName == "DataLocation" && (isstruct(values) || iscell(values))
            csvTable = [csvTable, dataLocationPaths(values)]; %#ok<AGROW>
        elseif isnumeric(values) || islogical(values) || isdatetime(values) ...
                || isstring(values) || iscategorical(values)
            csvTable.(variableName) = values;
        elseif iscell(values) && all(cellfun(@isScalarValue, values), 'all')
            % Empty values are written as empty text, so that the column
            % keeps one type
            values(cellfun(@isempty, values)) = {''};
            csvTable.(variableName) = values;
        end
    end
end

function pathTable = dataLocationPaths(dataLocations)
%dataLocationPaths One column per data location with the path of each row there
%   dataLocations is a struct array with one row per table row, or a cell
%   array with one struct array per table row when rows have different
%   numbers of data locations. The columns are named by the data
%   locations' Name, in the order they first occur; a row without a data
%   location of that name has an empty path.
    arguments
        dataLocations {mustBeA(dataLocations, ["struct", "cell"])}
    end

    numRows = size(dataLocations, 1);
    if isstruct(dataLocations)
        rows = num2cell(dataLocations, 2);
    else
        rows = dataLocations(:);
    end

    names = strings(1, 0);
    paths = strings(numRows, 0);
    for i = 1:numRows
        for location = reshape(rows{i}, 1, [])
            % A data location the model does not know has no name, and the
            % format from before data locations had uuids is keyed by name
            if ~isfield(location, 'Name') || isempty(location.Name)
                continue
            end
            columnIndex = find(names == string(location.Name), 1);
            if isempty(columnIndex)
                names(end+1) = string(location.Name); %#ok<AGROW>
                paths(:, end+1) = ""; %#ok<AGROW>
                columnIndex = numel(names);
            end
            % Without a root path on this computer only the subfolders are
            % known, which is not a path, so the cell is left empty
            if isfield(location, 'RootPath') && ~isempty(location.RootPath) ...
                    && ~isempty(location.Subfolders)
                paths(i, columnIndex) = fullfile(location.RootPath, location.Subfolders);
            end
        end
    end
    pathTable = array2table(paths, 'VariableNames', "DataLocation_" + names);
end

function tf = isScalarValue(value)
%isScalarValue Whether a cell of a table column holds one text, number, logical value or date, or nothing
%   An empty struct, as in Progress and Notebook, is still a structure and
%   does not count as nothing.
    isEmptyTextOrNumber = isempty(value) && (isnumeric(value) || isstring(value));
    tf = ischar(value) || isEmptyTextOrNumber || (isscalar(value) && (isstring(value) ...
        || isnumeric(value) || islogical(value) || isdatetime(value)));
end
