classdef VariableModel < utility.data.StorableCatalog %& utility.data.mixin.CatalogWithBackup

% Categories
%   Preset / Custom
%   Internal / Public?
%   Favorites

    % Todo:
    %   [x] Add subfolders. I.e if session folder should be further organized in subfolders.
    %   [ ] Methods for above...
    %
    %   [ ] Should internal variables be custom or preset? Preset...
    %   [ ] Flag for whether model data has changed...
    %   [ ] Add event for case where variable item is modified

    properties (Constant)
%         FileTypes
%         DataAdapters
    end

    properties (Constant, Hidden)
        ITEM_TYPE = 'Variable'
    end

    properties (Dependent, SetAccess = private)
        VariableNames
        NumVariables
    end

    properties (Access = private)
        DoNotify = true
        DataLocationNameChangedListener
        %DataLocationModel % Todo: needed?
    end

    events
        DataLocationNameChanged
        VariableAdded
        VariableRemoved
    end

    methods (Static) % Get empty and default item

        function S = getBlankItem()

            S = struct(...
                'VariableName', '', ...         % Name of variable
                'DataLocation', '', ...         % todo: rename DataLocationName? Name of datalocation where variable is stored.
                'DataLocationUuid', '', ...     % uuid of datalocation variable belongs to (internal)
                'Subfolder', '', ...            % Subfolder within sessionfolder where variable is saved to file (optional)
                'FileNameExpression', '', ...   % Part of filename, or whole name with {placeholders} (optional)
                'FileType', '', ...             % File type of variable
                'FileAdapter', '', ...          % File adapter to use for loading and saving variable
                'DataType', '', ...             % Datatype of variable: Will depend on file adapter
                'Alias', '', ...                % alias or "nickname" for variables
                'GroupName', '', ...            % Placeholder...
                'IsCustom', false, ...          % Is variable custom, i.e user made?
                'IsInternal', false, ...        % Flag for internal variables
                'IsFavorite', false, ...        % Flag for favorited variables
                'PathInFile', '');              % Path for variable in file if it is located within a container file, like .mat or .h5
        end

        function S = getDefaultItem(varName)
        % getDefaultItem -  Get default data variable configuration struct
        %
        %   A default variable configuration will use the default file
        %   adapter (i.e mat files) and it is Custom by default.
            S = nansen.config.varmodel.VariableModel.getBlankItem();

            S.VariableName = varName;
            S.DataLocation = '';
            S.FileType = '.mat';
            S.FileAdapter = 'Default';
            S.IsCustom = true;
        end
    end

    methods % Constructor

        function obj = VariableModel(varargin)

            % Superclass constructor. Loads given (or default) archive
            obj@utility.data.StorableCatalog(varargin{:})

            obj.updateDefaultValues() %  This should be temporary, to account for changes made during development
        end
    end

    methods % Set/get methods

        function numVariable = get.NumVariables(obj)
            numVariable = numel(obj.Data);
        end

        function variableNames = get.VariableNames(obj)
            variableNames = obj.ItemNames;
        end
    end

    methods

        function addDataLocationModel(obj, dataLocationModel)

            el = listener(dataLocationModel, 'DataLocationModified', ...
                @obj.onDataLocationModelModified);
            obj.DataLocationNameChangedListener = el;
        end

        function [S, isExistingEntry] = getVariableStructure(obj, varName)

            % An unknown name is expected here: it may be an alias, a file
            % name expression, or a variable that does not exist yet, so the
            % lookup must give an empty result instead of raising.
            idx = obj.getItemIndex(varName);
            S = obj.Data(idx);

            % Check if varname exists as alias:
            if isempty(S)
                S = obj.getVariableInfoFromField(varName, 'Alias');
            end

            % Check if varname exists as filename:
            if isempty(S)
                S = obj.getVariableInfoFromField(varName, 'FileNameExpression');
            end

            isExistingEntry = ~isempty(S);

            % Create a default variable structure
            if ~isExistingEntry
                S = obj.getDefaultItem(varName);
                S.IsCustom = true;
            end

            % Check if subfolder uses different fileseparator than current
            if contains(S.Subfolder, '/') && ~strcmp('/', filesep)
                S.Subfolder = strrep(S.Subfolder, '/', filesep);
            end
            if contains(S.Subfolder, '\') && ~strcmp('\', filesep)
                S.Subfolder = strrep(S.Subfolder, '\', filesep);
            end
        end

        function load(obj)
        %load Load list (csv or xml) with required/supported variables

            % The legacy rename reads the catalog file, so FilePath must
            % point at the file that is loaded, which can be the mat file
            % beside a requested json path.
            obj.resolveFilePath()
            obj.tempFixVariableNameInFile()
            load@utility.data.StorableCatalog(obj)
        end

        function view(obj)
            T = struct2table(obj.Data);
            disp(T)
        end

        function updateDefaultValues(obj)

            str = 'Not implemented yet';

            hasDataLocationUuid = isfield(obj.Data, 'DataLocationUuid');
            if ~hasDataLocationUuid
                dlModel = nansen.DataLocationModel();
            end

            fileAdapterList = nansen.dataio.listFileAdapters();

            for i = 1:numel(obj.Data)
                if isempty( obj.Data(i).FileAdapter ) || strcmp(obj.Data(i).FileAdapter, str)
                    obj.Data(i).FileAdapter = 'Default';
                end

                if ~hasDataLocationUuid
                    dlName = obj.Data(i).DataLocation;
                    dlItem = dlModel.getDataLocation(dlName);
                    obj.Data(i).DataLocationUuid = dlItem.Uuid;
                end
            end

            if ~isfield(obj.Data, 'DataType') % Infer from file adapter
                [obj.Data(:).DataType] = deal('');
                for i = 1:numel(obj.Data)
                    if ~strcmp(obj.Data(i).FileAdapter, 'Default')
                        isMatch = strcmp({fileAdapterList.FileAdapterName}, obj.Data(i).FileAdapter);
                        if any(isMatch)
                            fileAdapterFcn = str2func(fileAdapterList(isMatch).FunctionName);
                            obj.Data(i).DataType = fileAdapterFcn().DataType;
                        else
                            % pass
                        end
                    end
                end
            else
                % Normalize existing DataType to char. Todo: support string
                for i = 1:numel(obj.Data)
                    if isstring(obj.Data(i).DataType)
                        obj.Data(i).DataType = char(obj.Data(i).DataType);
                    end
                end
            end

            if ~isfield(obj.Data, 'Alias')
                [obj.Data(:).Alias] = deal('');
            end

            if ~isfield(obj.Data, 'GroupName')
                [obj.Data(:).GroupName] = deal('');
            end

            if ~isfield(obj.Data, 'IsCustom')
                [obj.Data(:).IsCustom] = deal(false);
            end

            if ~isfield(obj.Data, 'IsInternal')
                [obj.Data(:).IsInternal] = deal(false);
            end

            if ~isfield(obj.Data, 'IsFavorite')
                [obj.Data(:).IsFavorite] = deal(false);
            end

            if ~isfield(obj.Data, 'PathInFile')
                [obj.Data(:).PathInFile] = deal('');
            end
        end

        % % Variable interaction and utility methods

        function varName = findVariableByFilename(obj, filePath, mode, options)
        %findVariableByFilename - Find variables matching a file name
        %   varName = findVariableByFilename(OBJ,filePath) returns the name
        %   of the variable whose FileType equals the extension of filePath
        %   and whose FileNameExpression occurs in the file name, or '' when
        %   no variable matches. When the expressions of several variables
        %   occur in the name, only the variables with the longest expression
        %   match. When no expression occurs in the name, a variable without
        %   placeholders matches on FileType alone, provided it is the only
        %   such variable with that file type among the variables considered.
        %
        %   varName = findVariableByFilename(OBJ,filePath,MODE) also
        %   specifies what to return when several variables match. MODE
        %   must be:
        %       "first" - (default) Returns the first matching variable name
        %                 and warns.
        %       "all"   - Returns all matching names, as a cell array when
        %                 there are several.
        %
        %   varName = findVariableByFilename(...,DataLocation=NAME) only
        %   considers variables stored in the data location called NAME.
        %
        %   varName = findVariableByFilename(...,DefaultDataLocation=NAME)
        %   also names the project's default data location. A variable with
        %   an empty or 'DEFAULT' data location belongs to the default data
        %   location. When this name is not given, such a variable is
        %   considered whatever DataLocation is.
        %
        %   varName = findVariableByFilename(...,PlaceholderValues=VALUES)
        %   supplies the values for placeholders such as {sessionID} in a
        %   FileNameExpression, as a struct with one field per placeholder.
        %   An expression with placeholders must match the whole file name
        %   once expanded, and is skipped when its values are not given.

            arguments
                obj
                filePath (1,:) char
                mode (1,1) string {mustBeMember(mode, ["first", "all"])} = "first"
                options.DataLocation (1,1) string = missing
                options.DefaultDataLocation (1,1) string = missing
                options.PlaceholderValues (1,1) struct = struct()
            end

            variables = obj.Data;
            if ~ismissing(options.DataLocation)
                isInDataLocation = isVariableInDataLocation(variables, ...
                    options.DataLocation, options.DefaultDataLocation); % Local function
                variables = variables(isInDataLocation);
            end

            [~, name, ext] = fileparts(filePath);
            fileName = [name, ext];

            filenameExpressions = {variables.FileNameExpression};
            fileTypes = {variables.FileType};

            isEmpty = cellfun(@isempty, filenameExpressions);
            matchesFiletype = strcmp(fileTypes, ext);
            [matchesFilename, isWholeNameMatch] = matchFileName(fileName, filePath, ...
                filenameExpressions, fileTypes, options.PlaceholderValues); % Local function

            % Find the longest match. An expression with placeholders names
            % the whole file, so it outranks any part-of-name match.
            matchedFilenameExpressions = filenameExpressions(matchesFilename);
            matchLength = cellfun(@numel, matchedFilenameExpressions);
            matchLength(isWholeNameMatch(matchesFilename)) = inf;
            maxLength = max(matchLength);
            matchedFilenameExpressions = unique( matchedFilenameExpressions(matchLength == maxLength) );

            % Refine match by only the longest matches
            matchesFilename = cellfun(@(expr) ...
                any(strcmp(matchedFilenameExpressions, expr)), ...
                filenameExpressions, 'UniformOutput', true);

            isMatch = matchesFiletype & matchesFilename & ~isEmpty;

            warnMultiple = false;
            if ~any(isMatch)
                % An expression with placeholders is a complete specification
                % of the file name, so it takes no part in the type-only fallback.
                isMatch = matchesFiletype & ~isWholeNameMatch;
                if sum(isMatch) == 1
                    matchedIdx = find(isMatch);
                else
                    matchedIdx = [];
                end

            elseif sum(isMatch) > 1
                if mode == "first"
                    matchedIdx = find(isMatch, 1, 'first');
                    warnMultiple = true;
                else
                    matchedIdx = find(isMatch);
                end
            else
                matchedIdx = find(isMatch);
            end

            if ~isempty(matchedIdx)
                varName = {variables(matchedIdx).VariableName};
                if warnMultiple
                    warning('Multiple matching variables were detected, selected first one (%s)', varName{1})
                end
            else
                varName = '';
            end

            if isscalar(varName)
                varName = varName{1};
            end
        end

        function fileAdapter = getFileAdapter(obj, variableName)
            [filePath, variableInfo] = obj.getDataFilePath(variableName);
            fileAdapterFcn = obj.getFileAdapterFcn(variableInfo);
            fileAdapter = fileAdapterFcn(filePath);
        end

        function fileAdapterFcn = getFileAdapterFcn(obj, variableInfo)
        %getFileAdapterFcn Get function handle for creating file adapter

            fileAdapterList = nansen.dataio.listFileAdapters();

            if ischar(variableInfo)
                [~, variableInfo] = obj.getDataFilePath(variableInfo);
            end

            % Find file adapter match for name
            isMatch = strcmp({fileAdapterList.FileAdapterName}, variableInfo.FileAdapter);

            if ~any(isMatch)
                error('File adapter was not found')
            elseif sum(isMatch) > 1
                error('This is a bug. Please report')
            end

            fileAdapterFcn = str2func(fileAdapterList(isMatch).FunctionName);
        end

        function varNames = getVariableNamesOfType(obj, typeName)
        %getVariableNamesOfType Get name of variables of specified datatype
        %
        %   Syntax:
        %       varNames = obj.getVariableNamesOfType(typeName) returns a
        %       cell array of variable names. The variable names represent
        %       all the variables in the model of the specified datatype
        %       iven by typeName
        %
        %   Input arguments:
        %       typeName - A character vector or a string of a data type.
        %           Note: This is case sensitive. Todo: Should it be?
        %
        %   Output arguments:
        %       varNames - A cell array of character vectors. If no
        %       variables were found for the given type, the cell array
        %       contains one element, 'N/A'. Todo: Return empty cell array?

            allDataTypes = {obj.Data.DataType};
            isOfGivenType = strcmp(allDataTypes, typeName);
            varNames = {obj.Data(isOfGivenType).VariableName};
        end

        function addDataVariableSet(obj, variableList)
        % addDataVariableSet - Add a set of variables to the variable model
        %
        %   Inputs:
        %       variableList - variableList is a struct array of variable
        %       configurations

            if isempty(variableList); return; end

            dataLocationModel = nansen.DataLocationModel(); % dependent prop?

            % A model without a writable data location has no default, so
            % the default is only looked up for a variable that needs it.
            defaultDataLocation = [];

            % Insert variable specifications to the model
            for j = 1:numel(variableList)
                thisName = variableList(j).VariableName;

                if ~any(obj.containsItem(thisName))
                    if useDefaultDataLocation(variableList(j).DataLocation)     % Local function
                        if isempty(defaultDataLocation)
                            defaultDataLocation = dataLocationModel.getDefaultDataLocation();
                        end
                        variableList(j).DataLocation = defaultDataLocation.Name;
                        variableList(j).DataLocationUuid = defaultDataLocation.Uuid;
                    end

                    obj.insertItem(variableList(j));
                end
            end
            obj.save()
        end

        function removeDataVariableSet(obj, variableList)
        % removeDataVariables - Remove a set of data variables
        %
        %   Inputs:
        %       variableList - variableList is a string array of names
        %           of variables to remove

        %   Note: This is most likely not going to be used. User should
        %   instead remove variables individually.

        %   Todo:
        %       [ ] backup items that are removed...

            for i = 1:numel(variableList)
                thisName = variableList(i);

                if any(obj.containsItem(thisName))
                    obj.removeItem(thisName)
                end
            end
            obj.save()
        end

        function data = getVariableSet(obj, flag)

            if nargin < 2 || isempty(flag)
                flag = 'public';
            end

            flag = validatestring(flag, {'all', 'public', 'internal'}, 1);

            keep = true(size(obj.Data));

            if strcmp(flag, 'all')
                % Keep all
            elseif strcmp(flag, 'public')
                keep = keep & ~[obj.Data.IsInternal];
            elseif strcmp(flag, 'internal')
                keep = keep & [obj.Data.IsInternal];
            end

            data = obj.Data(keep);
        end
    end

    methods % Todo: Move to nansen.dataio.DataVariable
        function fileName = lookForFile(obj, folderPath, variableInfo, options)

            % Todo: Add FEX:recursiveDir as dependency and ensure the
            % following works:
            % % nvPairs = {...
            % %     "FileType", S.FileType, ...
            % %     "Expression", S.FileNameExpression ...
            % %     };
            % %
            % % L = recursiveDir(sessionFolder, nvPairs{:});

            arguments
                obj
                folderPath (1,1) string
                variableInfo
                options.FilterFcn = []
                options.PlaceholderValues (1,1) struct = struct()
            end

            import nansen.config.varmodel.FileNamePattern

            if isa(variableInfo, 'char')
                variableInfo = obj.getVariableStructure(variableInfo);
            end

            fileType = variableInfo.FileType;

            if ~strncmp(fileType, '.', 1)
                fileType = ['.', fileType];
            end

            % An expression with placeholders names the whole file, so it is
            % used as it is once expanded. Any other expression is a part of
            % the file name and is wrapped in wildcards.
            if FileNamePattern.hasPlaceholder(variableInfo.FileNameExpression)
                expression = FileNamePattern.expand(variableInfo.FileNameExpression, ...
                    options.PlaceholderValues);
                expression = FileNamePattern.toFileName(expression, fileType);
            else
                expression = obj.patternToWildcardExpression(variableInfo.FileNameExpression, fileType);
            end

            L = dir(fullfile(folderPath, expression));
            L = L(~strncmp({L.name}, '.', 1));

            if ~isempty(options.FilterFcn)
                L = L(options.FilterFcn({L.name}));
            end

            % A variable describes one file, so several matches mean the
            % expression is not specific enough.
            if isscalar(L)
                fileName = L.name;
            elseif numel(L) > 1
                error('NANSEN:VariableModel:AmbiguousFileMatch', ...
                    ['Several files match the variable "%s" in "%s": %s. Give the ', ...
                    'variable a file name expression that matches only one of them.'], ...
                    variableInfo.VariableName, folderPath, strjoin({L.name}, ', '))
            else
                fileName = '';
            end
        end

        function wildCardExpression = patternToWildcardExpression(obj, filenamePattern, fileExtension)

            arguments
                obj (1,1) nansen.config.varmodel.VariableModel %#ok<INUSA>
                filenamePattern (1,1) string
                fileExtension (1,1) string = missing
            end

            wildCardExpression = filenamePattern;

            if startsWith(wildCardExpression, "^")
                wildCardExpression = extractAfter(wildCardExpression, "^");
            else
                if ~startsWith(wildCardExpression, '*')
                    wildCardExpression = "*" + wildCardExpression;
                end
            end

            if endsWith(wildCardExpression, '$')
                wildCardExpression = extractBefore(wildCardExpression, '$');
            else
                if ~ismissing(fileExtension) && ~endsWith(wildCardExpression, fileExtension)
                    wildCardExpression = wildCardExpression + "*" + fileExtension; % Todo: '*' + expression + '*' + fileType <- Is this necessary???
                elseif ~endsWith(wildCardExpression, '*')
                    wildCardExpression = wildCardExpression + "*";
                end
            end

            while contains(wildCardExpression, '**') % Ensure we dont have doubles
                wildCardExpression = strrep(wildCardExpression, '**', '*');
            end
        end

        function tf = isFileNameMatch(obj, fileName, expression, fileType, options)
        %isFileNameMatch - True when a file name expression finds a file
        %   TF = isFileNameMatch(OBJ,fileName,EXPRESSION,fileType) is true
        %   when the wildcard search that lookForFile runs for EXPRESSION
        %   and fileType would match the whole of fileName.
        %
        %   TF = isFileNameMatch(...,PlaceholderValues=VALUES) supplies the
        %   values for placeholders such as {sessionID} in EXPRESSION, as a
        %   struct with one field per placeholder. An expression with
        %   placeholders must match the whole of fileName once expanded, as
        %   in lookForFile. It does not match when a placeholder is unknown
        %   or has no value in VALUES.

            arguments
                obj (1,1) nansen.config.varmodel.VariableModel
                fileName (1,:) char
                expression (1,:) char
                fileType (1,:) char
                options.PlaceholderValues (1,1) struct = struct()
            end

            import nansen.config.varmodel.FileNamePattern

            if ~isempty(fileType) && ~strncmp(fileType, '.', 1)
                fileType = ['.', fileType];
            end

            if FileNamePattern.hasPlaceholder(expression)
                tf = isExpandedNameMatch(fileName, expression, fileType, ...
                    options.PlaceholderValues); % Local function
            else
                wildcard = obj.patternToWildcardExpression(expression, fileType);
                tf = ~isempty( regexp(fileName, FileNamePattern.toRegexp(wildcard), 'once') );
            end
        end
    end

    methods (Static)
        function expression = suggestFileNameExpression(fileName, sessionID)
        %suggestFileNameExpression - Propose an expression for a session's file
        %   EXPRESSION = suggestFileNameExpression(fileName,sessionID)
        %   returns fileName with sessionID and the extension removed and
        %   separators trimmed from both ends, or * when nothing is left.
        %   The session ID is removed from the whole file name, since a
        %   session ID derived from a file name can include the extension.
        %   The result finds the file again in any session folder that
        %   holds one file of its type.
            fileName = char(fileName);
            [~, ~, extension] = fileparts(fileName);

            expression = fileName;
            if ~isempty(sessionID)
                expression = strrep(expression, char(sessionID), '');
            end

            % Lookups append the file type themselves, so the extension
            % stays out of the expression.
            if ~isempty(extension) && endsWith(expression, extension)
                expression = expression(1:end-numel(extension));
            end
            expression = regexprep(expression, '^[_-]+|[_-]+$', '');

            if isempty(expression)
                expression = '*';
            end
        end
    end

    methods % Override superclass methods
        function newItem = insertItem(obj, newItem)
            import nansen.config.varmodel.event.VariableAddedEventData
            newItem = obj.updateVariableDataType(newItem);
            newItem = insertItem@utility.data.StorableCatalog(obj, newItem);

            if obj.DoNotify
                eventData = VariableAddedEventData(newItem);
                obj.notify('VariableAdded', eventData)
            end

            if ~nargout
                clear newItem
            end
        end

        function removeItem(obj, itemName)
            import nansen.config.varmodel.event.VariableRemovedEventData
            removeItem@utility.data.StorableCatalog(obj, itemName);

            if obj.DoNotify
                eventData = VariableRemovedEventData(itemName);
                obj.notify('VariableRemoved', eventData)
            end
        end
    end

    methods (Hidden, Access = {?nansen.config.varmodel.VariableModelApp, ?nansen.app.setup.SetupWizard})
        function setVariableList(obj, S)
            obj.Data = S;
        end
    end

    methods (Static) % Validation of variable lists
        function [isValid, message] = validateVariableNames(variableList)
        %validateVariableNames Check that custom variables have valid, unique names
        %
        %   [isValid, message] = validateVariableNames(variableList) checks
        %   the names of the custom variables in variableList, a struct array
        %   of variable items. isValid is false if a custom variable has no
        %   name, a name that is not a valid MATLAB identifier, or a name that
        %   another variable in the list also has. message then describes
        %   each problem on a line of its own and is empty otherwise.
        %
        %   Session objects expose each variable as a dynamic property, so a
        %   name has to be a valid MATLAB identifier that no other variable
        %   uses. Only custom variables are checked, because their names are
        %   the ones users enter; preset variables are named in code. A
        %   variable is referred to by its position among the preset, custom
        %   or internal variables, which is how the variable model app lists
        %   them.

            arguments
                variableList struct
            end

            isValid = true;
            message = '';

            if isempty(variableList); return; end

            isCustom = logical([variableList.IsCustom]);
            variableNames = cellfun(@char, {variableList.VariableName}, ...
                'UniformOutput', false);

            problems = {};

            for i = find(isCustom)
                thisName = variableNames{i};
                if isempty(strtrim(thisName))
                    problem = sprintf('%s has no name.', getVariableLabel(variableList, i));
                elseif ~isvarname(thisName)
                    problem = sprintf(['%s is named "%s", but a variable name must ', ...
                        'start with a letter and contain only letters, numbers ', ...
                        'and underscores.'], getVariableLabel(variableList, i), thisName);
                else
                    problem = '';
                end

                if ~isempty(problem)
                    problems{end+1} = problem; %#ok<AGROW>
                end
            end

            % A name shared by several variables is reported once. Blank
            % names are left out because they are already reported above.
            [uniqueNames, ~, nameIndex] = unique(variableNames);
            for i = 1:numel(uniqueNames)
                holders = find(nameIndex == i)';
                isReportable = numel(holders) > 1 && ...
                    ~isempty(strtrim(uniqueNames{i})) && any(isCustom(holders));

                if isReportable
                    labels = arrayfun(@(j) getVariableLabel(variableList, j), ...
                        holders, 'UniformOutput', false);
                    if numel(holders) == 2
                        quantifier = 'both';
                    else
                        quantifier = 'all';
                    end
                    problem = sprintf(['%s and %s are %s named "%s", but variable ', ...
                        'names must be unique.'], strjoin(labels(1:end-1), ', '), ...
                        labels{end}, quantifier, uniqueNames{i});
                    problems{end+1} = problem; %#ok<AGROW>
                end
            end

            if ~isempty(problems)
                isValid = false;
                problems = cellfun(@(str) [upper(str(1)), str(2:end)], ...
                    problems, 'UniformOutput', false);
                message = strjoin(problems, newline);
            end
        end

        function [isValid, message] = validateFileNameExpressions(variableList)
        %validateFileNameExpressions Check the placeholders in file name expressions
        %
        %   [isValid, message] = validateFileNameExpressions(variableList)
        %   checks the FileNameExpression of every variable in variableList,
        %   a struct array of variable items. isValid is false if an
        %   expression has a placeholder that FileNamePattern does not list,
        %   such as {sessionId}. message then describes each problem on a
        %   line of its own and is empty otherwise.
        %
        %   Every variable is checked, because the variable model app lets
        %   users edit the file name expression of preset variables too. A
        %   variable is referred to by its position among the preset, custom
        %   or internal variables, as in validateVariableNames.
        %
        %   See also nansen.config.varmodel.FileNamePattern.isValid

            arguments
                variableList struct
            end

            isValid = true;
            message = '';

            problems = {};

            for i = 1:numel(variableList)
                [isExpressionValid, problem] = nansen.config.varmodel.FileNamePattern.isValid( ...
                    variableList(i).FileNameExpression);
                if ~isExpressionValid
                    label = getVariableLabel(variableList, i);
                    problems{end+1} = sprintf('%s%s: %s', upper(label(1)), label(2:end), problem); %#ok<AGROW>
                end
            end

            if ~isempty(problems)
                isValid = false;
                message = strjoin(problems, newline);
            end
        end
    end

    methods (Access = protected)

        function item = validateItem(obj, item)
            item = validateItem@utility.data.StorableCatalog(obj, item);
            nansen.config.varmodel.FileNamePattern.assertValid(item.FileNameExpression)

            % Session objects expose each variable as a dynamic property, so
            % the name has to be a valid MATLAB identifier.
            if ~isvarname(item.VariableName)
                error('NANSEN:VariableModel:InvalidVariableName', ...
                    ['"%s" is not a valid data variable name. A name must ', ...
                    'start with a letter and contain only letters, numbers ', ...
                    'and underscores.'], item.VariableName)
            end

            if isempty(item.FileAdapter)
                % Todo: Have defaults for different filetypes...
                item.FileAdapter = 'Default';
            end

            if strcmp(item.DataLocation, 'DEFAULT')
                dataLocationModel = nansen.DataLocationModel();
                item.DataLocation = dataLocationModel.DefaultDataLocation;
            end
        end
    end

    methods (Access = private)

        function S = getVariableInfoFromField(obj, varName, fieldName)
        %getVariableInfoFromField Get variable info from fieldname of Data
            S = struct.empty;

            names = {obj.Data.(fieldName)};
            isMatch = strcmp(names, varName);

            if any(isMatch) && sum(isMatch) == 1
                S = obj.Data(isMatch);
            elseif any(isMatch) && sum(isMatch) > 1
                %warning('Found multiple matched variables, selected to first')
                isMatch = find(isMatch, 1, 'first');
                S = obj.Data(isMatch);
            end
        end

        function tempFixVariableNameInFile(obj)
        %tempFixVariableNameInFile Rename VariableList to Data...
        %
        %   Only a mat file can carry the legacy variable name, and whos
        %   can not read anything else, so a catalog stored as json is
        %   skipped.
            if isfile(obj.FilePath) && strcmp(obj.getFormatFromPath(obj.FilePath), 'mat')
                S = whos('-file', obj.FilePath);

                if any(strcmp({S.name}, 'VariableList'))
                    S = load(obj.FilePath);
                    obj.Data = S.VariableList;
                    obj.Preferences = struct();

                    obj.save()
                end
            end
        end

        function onDataLocationModelModified(obj, src, evt)

            if strcmp(evt.DataField, 'Name')
                newName = evt.NewValue;
                dataLocationItem = src.getDataLocation(newName);

                obj.updateVariableDataLocation(dataLocationItem)
            end
        end

        function updateVariableDataLocation(obj, dataLocationItem)
        %updateVariableDataLocation Update datalocation name for variables
        %
        %   This method is used to make sure the datalocation name is
        %   up-to-date with the name of the data location model

            %isDirty = false;

            dlUuid = dataLocationItem.Uuid;
            dlName = dataLocationItem.Name;

            for i = 1:numel(obj.Data)
                if strcmp( obj.Data(i).DataLocationUuid, dlUuid )
                    obj.Data(i).DataLocation = dlName;
                    %isDirty = true;
                end
            end

            evtData = event.EventData;
            obj.notify('DataLocationNameChanged', evtData);
        end
    end

    methods (Access = ?nansen.config.varmodel.VariableModelUI)
        function enableNotifications(obj)
            obj.DoNotify = true;
        end

        function disableNotifications(obj)
            obj.DoNotify = false;
        end
    end

    methods (Static)

        function pathString = getDefaultFilePath()
        %getDefaultFilePath Get filepath for loading/saving filepath settings

            error('NANSEN:DefaultVariableModelNotImplemented', ...
                ['Please specify a file path for a file variable model. ' ...
                'There is currently no implementation of a default model.'])
        end
    end

    methods (Static)

        function className = getFileAdapterFunctionName(fileAdapterName)
            % Todo: This step should not be necessary...
            switch fileAdapterName
                case 'ImageStack'
                    className = 'nansen.stack.ImageStack';
            end
        end
    end

    methods (Static) % Todo: Should be moved to a data variable class
        function variableItem = updateVariableDataType(variableItem)
            fileAdapterList = nansen.dataio.listFileAdapters();
            if ~strcmp(variableItem.FileAdapter, 'Default')
                isMatch = strcmp({fileAdapterList.FileAdapterName}, variableItem.FileAdapter);
                if any(isMatch)
                    fileAdapterFcn = str2func(fileAdapterList(isMatch).FunctionName);

                    variableItem.DataType = fileAdapterFcn().DataType;
                else
                    % pass
                end
            end
        end
    end
end

% Local utility functions
function tf = useDefaultDataLocation(dataLocationName)
    tf = strcmp(dataLocationName, 'DEFAULT') || isempty(dataLocationName);
end

function [isMatch, isWholeName] = matchFileName(fileName, filePath, expressions, fileTypes, values)
%matchFileName - Test each file name expression against a file name
%   An expression with placeholders must match the whole file name once
%   expanded, and cannot match while a value is missing. Any other
%   expression matches when it occurs anywhere in filePath.

    arguments
        fileName (1,:) char
        filePath (1,:) char
        expressions cell
        fileTypes cell
        values (1,1) struct
    end

    import nansen.config.varmodel.FileNamePattern

    isMatch = false(size(expressions));
    isWholeName = false(size(expressions));

    for i = 1:numel(expressions)
        expression = expressions{i};

        if FileNamePattern.hasPlaceholder(expression)
            isWholeName(i) = true;
            isMatch(i) = isExpandedNameMatch(fileName, expression, fileTypes{i}, values);
        else
            isMatch(i) = ~isempty(regexp(filePath, expression, 'once'));
        end
    end
end

function tf = isExpandedNameMatch(fileName, expression, fileType, values)
%isExpandedNameMatch - True when an expression with placeholders names a file
%   The expression is expanded with the struct VALUES and given the
%   extension fileType. It must then match the whole of fileName, where *
%   stands for any characters. It cannot match while a placeholder is
%   unknown or has no value.

    arguments
        fileName (1,:) char
        expression (1,:) char
        fileType (1,:) char
        values (1,1) struct
    end

    import nansen.config.varmodel.FileNamePattern

    tf = FileNamePattern.canExpand(expression, values);

    if tf
        expectedName = FileNamePattern.toFileName( ...
            FileNamePattern.expand(expression, values), fileType);
        tf = ~isempty( regexp(fileName, FileNamePattern.toRegexp(expectedName), 'once') );
    end
end

function tf = isVariableInDataLocation(variables, dataLocationName, defaultDataLocationName)
%isVariableInDataLocation - True for variables stored in the named data location
%   A variable with an empty or 'DEFAULT' data location belongs to the
%   default data location. It is placed there when the default's name is
%   known and kept as a candidate otherwise.
    variableDataLocations = {variables.DataLocation};
    isUnresolved = cellfun(@useDefaultDataLocation, variableDataLocations);

    tf = strcmp(variableDataLocations, char(dataLocationName));
    if ismissing(defaultDataLocationName)
        tf = tf | isUnresolved;
    else
        isDefault = strcmp(dataLocationName, defaultDataLocationName);
        tf = tf | (isUnresolved & isDefault);
    end
end

function label = getVariableLabel(variableList, index)
%getVariableLabel Refer to a variable by its position among its own kind
%
%   Variables are either preset, custom or internal, and the variable model
%   app lists each kind on a page of its own, so a variable is referred to
%   by its position within its kind.
    isInternal = logical([variableList(1:index).IsInternal]);
    isCustom = logical([variableList(1:index).IsCustom]);

    if isInternal(end)
        kindName = 'internal';
        isSameKind = isInternal;
    elseif isCustom(end)
        kindName = 'custom';
        isSameKind = isCustom & ~isInternal;
    else
        kindName = 'preset';
        isSameKind = ~isCustom & ~isInternal;
    end

    label = sprintf('%s variable %d', kindName, sum(isSameKind));
end
