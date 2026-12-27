classdef Dsm2DataLocationModelTest < matlab.unittest.TestCase
    %Dsm2DataLocationModelTest Converting a Dataset Structure Model to NANSEN items
    %
    %   Uses the model written for Garad and Lessmann (2022): one flat folder
    %   of ABF files named <yyMMdd>_<slice><repeat>.ABF, a cell entity with no
    %   folder of its own, and a recording entity per file.
    %
    %   Extraction rules are checked by running them through NANSEN's own
    %   extraction, so the tests assert the values NANSEN will produce rather
    %   than the text of the rules.
    %
    %   Run tests:
    %       runtests('nansen.unittest.config.Dsm2DataLocationModelTest')

    properties (Constant)
        FileName = '170518_1a.ABF'
    end

    properties
        DataLocations
        Variables
        Report
    end

    properties (TestParameter)
        regexCase = { ...
            {'^(\d{6}_\d+[a-z])\.ABF$', '170518_1a'}, ...
            {'^(\d{6}_\d+)[a-z]\.ABF$', '170518_1'}, ...
            {'^\d{6}_(\d+)[a-z]\.ABF$', '1'}, ...
            {'\.(ABF|abf)$', 'ABF'}, ...
            {'^\d{6}_\d+[a-z]', '170518_1a'}, ...
            {'(?i)A(\.abf)$', '.ABF'}, ...
            {'(?i)(abf|xyz)$', 'ABF'}}
        % Patterns whose capture group can not be moved out of the pattern,
        % or whose prefix has a quantifier other than {n} or an
        % alternation, which a lookbehind may match differently. The
        % second element is part of the reason the conversion gives.
        refusedRegexCase = struct( ...
            'quantifiedGroup', {{'^(\d)+_', "quantified"}}, ...
            'groupInOptionalGroup', {{'^run(?:-(\d+))?$', "inside another group"}}, ...
            'groupInGroup', {{'^(?:sub-(\w+))_', "inside another group"}}, ...
            'starPrefix', {{'^.*_(\d+)[a-z]\.ABF$', "quantifier other than {n}"}}, ...
            'plusPrefix', {{'^\w+(\d{2})', "quantifier other than {n}"}}, ...
            'openRangePrefix', {{'^\d{2,}_(\d+)', "quantifier other than {n}"}}, ...
            'optionalPrefix', {{'^(?:sub-)?(\w+)', "quantifier other than {n}"}}, ...
            'rangePrefix', {{'^\w{2,4}_(\d+)', "quantifier other than {n}"}}, ...
            'alternationInPrefixGroup', {{'^(?:ab|a)(\w+)', "quantifier other than {n}"}})
        % Bounds past the end of the 13 characters of FileName give the
        % characters that are there, as a Python slice does.
        sliceCase = { ...
            {'0:6', '170518'}, {':', '170518_1a.ABF'}, {'9:', '.ABF'}, ...
            {':-4', '170518_1a'}, {'7:-4', '1a'}, {'-3:', 'ABF'}, {'-4:-3', '.'}, ...
            {'7:9', '1a'}, {'-4:-1', '.AB'}, {'0:20', '170518_1a.ABF'}, {'7:20', '1a.ABF'}, ...
            {'15:20', ''}, {'20:', ''}, {'-20:', '170518_1a.ABF'}, {'-20:-4', '170518_1a'}, {':-20', ''}}
        refusedSliceCase = {'5:3', '-1:-3', '0:0', '-3:5'}
    end

    methods (TestClassSetup)
        function convertGarad(testCase)
            fixture = fullfile(fileparts(fileparts(fileparts(mfilename('fullpath')))), ...
                '+fixture', 'datasetstructure', 'garad-2022.json');
            [testCase.DataLocations, testCase.Variables, testCase.Report] = ...
                nansen.config.dloc.dsm2DataLocationModel(fixture);
        end
    end

    methods (Access = private)
        function value = extract(testCase, variableName)
        %extract Run a converted metadata rule on the example file name
            rule = testCase.DataLocations.MetaDataDef( ...
                strcmp({testCase.DataLocations.MetaDataDef.VariableName}, variableName));
            value = nansen.config.dloc.DataLocationModel.applyExtractionPattern( ...
                testCase.FileName, rule.StringDetectMode, rule.StringDetectInput);
        end

        function verifyReported(testCase, elementPart)
            testCase.verifyTrue(any(contains(testCase.Report.Element, elementPart)), ...
                sprintf('Expected the report to mention %s.', elementPart))
        end

        function verifyNotReported(testCase, elementPart)
            testCase.verifyFalse(any(contains(testCase.Report.Element, elementPart)), ...
                sprintf('%s was mapped and should not be in the report.', elementPart))
        end

        function model = garadModel(~)
        %garadModel The decoded model of the Garad fixture, to modify in a test
            fixture = fullfile(fileparts(fileparts(fileparts(mfilename('fullpath')))), ...
                '+fixture', 'datasetstructure', 'garad-2022.json');
            model = jsondecode(fileread(fixture));
        end

        function model = twoEnvironmentsModel(testCase)
        %twoEnvironmentsModel The decoded model with root paths for two environments, to modify in a test
        %
        %   The data location raw has a path for windows-lab and two for
        %   mac-analysis, processed has one for mac-analysis, and
        %   mac-analysis is the active environment.
            model = jsondecode(fileread(testCase.twoEnvironmentsFixture()));
        end

        function fixture = twoEnvironmentsFixture(~)
        %twoEnvironmentsFixture Path of the model file with root paths for two environments
            fixture = fullfile(fileparts(fileparts(fileparts(mfilename('fullpath')))), ...
                '+fixture', 'datasetstructure', 'two-environments.json');
        end
    end

    methods (Test)

        function testOneReadOnlyLocationOfFiles(testCase)
            dataLocation = testCase.DataLocations;
            testCase.verifyNumElements(dataLocation, 1)
            testCase.verifyEqual(dataLocation.Name, 'garad')
            testCase.verifyEqual(dataLocation.Type.Name, 'recorded')

            level = dataLocation.SubfolderStructure;
            testCase.verifyNumElements(level, 1)
            testCase.verifyEqual(level.Type, 'Session')
            testCase.verifyFalse(level.IsFolder, 'Each recording is a file, not a folder.')
            testCase.verifyEqual(level.Expression, '^\d{6}_\d+[a-z]\.ABF$')
            testCase.verifyEqual(level.IgnoreList, {}, ...
                'Exclude patterns must not become substring ignores; "." would drop every file.')

            testCase.verifyEqual(dataLocation.RootPath.Value, '/data/garad-2022')
            testCase.verifyEqual(dataLocation.RootPath.DiskType, 'Local')
        end

        function testRecordingIsTheSessionAndCellTheSubject(testCase)
            testCase.verifyEqual(testCase.extract('Session ID'), '170518_1a')
            testCase.verifyEqual(testCase.extract('Subject ID'), '170518_1')
        end

        function testRecordingDateUsesItsFormat(testCase)
            rule = testCase.DataLocations.MetaDataDef( ...
                strcmp({testCase.DataLocations.MetaDataDef.VariableName}, 'Experiment Date'));
            testCase.verifyEqual(rule.StringDetectMode, 'expr', ...
                'A slice with a stop becomes an expr rule, which a shorter name can not overrun.')
            testCase.verifyEqual(rule.StringFormat, 'yyMMdd')
            testCase.verifyEqual(testCase.extract('Experiment Date'), '170518')
        end

        function testAbsentTimeIsLeftUnset(testCase)
            rule = testCase.DataLocations.MetaDataDef( ...
                strcmp({testCase.DataLocations.MetaDataDef.VariableName}, 'Experiment Time'));
            testCase.verifyEmpty(rule.SubfolderLevel)
        end

        function testAbfFileBecomesAVariable(testCase)
            variable = testCase.Variables;
            testCase.verifyNumElements(variable, 1)
            testCase.verifyEqual(variable.VariableName, 'abf')
            testCase.verifyEqual(variable.FileNameExpression, '^*.ABF$')
            testCase.verifyEqual(variable.FileType, '.ABF')
            testCase.verifyEqual(variable.DataLocation, 'garad')
            testCase.verifyEqual(variable.DataLocationUuid, testCase.DataLocations.Uuid)
            testCase.verifyEqual(variable.FileAdapter, 'Default', ...
                'NANSEN has no ABF file adapter.')
        end

        function testReportListsWhatWasNotMapped(testCase)
            testCase.verifyReported("metadataDefinitions[slice_number]")
            testCase.verifyReported("metadataDefinitions[protocol_repeat]")
            testCase.verifyReported("entityRelationships")
            testCase.verifyReported("excludePatterns")
            testCase.verifyReported("filePatterns[abf].isRequired")
            testCase.verifyReported("filePatterns[abf].fileAdapter")
        end

        function testReportLeavesOutWhatWasMapped(testCase)
            testCase.verifyNotReported("metadataDefinitions[cell_id]")
            testCase.verifyNotReported("metadataDefinitions[recording_id]")
            testCase.verifyNotReported("metadataDefinitions[recording_date]")
            testCase.verifyNotReported("dataCategory")
            testCase.verifyNotReported("entityTypes[")
        end

        function testStructuralLevelIsUntypedWithoutASubjectEntity(testCase)
            % Without the relationship, no entity type is the subject. A
            % structural level has no entity type, and must not be taken
            % for the level of the missing subject.
            model = rmfield(testCase.garadModel(), 'entityRelationships');
            layout = model.dataLocations.filesystemSource.entityLayout;
            model.dataLocations.filesystemSource.entityLayout = ...
                {struct('name', 'days', 'matchPattern', '^\d{6}$'), layout};

            dataLocation = nansen.config.dloc.dsm2DataLocationModel(model);

            testCase.verifyEqual({dataLocation.SubfolderStructure.Type}, {'', 'Session'})
        end

        function testSessionsMergedAcrossSubjectsAreReported(testCase)
            % A folder per cell above the recording files: recordings with
            % the same name in two cell folders get one Session ID.
            model = testCase.garadModel();
            layout = model.dataLocations.filesystemSource.entityLayout;
            model.dataLocations.filesystemSource.entityLayout = ...
                {struct('name', 'cells', 'entityType', 'cell', 'matchPattern', '^\d{6}_\d+$'), layout};

            [dataLocation, ~, report] = nansen.config.dloc.dsm2DataLocationModel(model);

            testCase.verifyEqual({dataLocation.SubfolderStructure.Type}, {'Subject', 'Session'})
            isRow = report.Element == "dataLocations[garad].entityLayout[recording-files]";
            testCase.verifyTrue(any(isRow & contains(report.Reason, "under different cell folders")))
            testCase.verifyFalse(any(contains(testCase.Report.Reason, "Session IDs are taken")), ...
                'A session level with no entity level above it has nothing to merge across.')
        end

        function testRootPathsOfActiveEnvironmentAreConverted(testCase)
            % NANSEN scans every root path of a data location, so a path
            % of another computer must not become one.
            [dataLocations, ~, report] = ...
                nansen.config.dloc.dsm2DataLocationModel(testCase.twoEnvironmentsModel());

            raw = dataLocations(strcmp({dataLocations.Name}, 'raw'));
            testCase.verifyEqual({raw.RootPath.Value}, ...
                {'/Volumes/DATA/TwoPhoton', '/Volumes/MIRROR/TwoPhoton'}, ...
                'The paths of the active environment, the lower priority value first.')
            processed = dataLocations(strcmp({dataLocations.Name}, 'processed'));
            testCase.verifyEqual({processed.RootPath.Value}, {'/Volumes/DATA/Processed/TwoPhoton'})

            isRow = report.Element == "dataLocations[raw].rootStoragePaths[lab-windows]";
            testCase.verifyTrue(any(isRow & contains(report.Reason, "environment 'windows-lab'")))
            testCase.verifyFalse(any(contains(report.Element, "rootStoragePaths[analysis-mac]")), ...
                'A converted root path is not in the report.')
        end

        function testDataLocationWithoutPathForActiveEnvironmentIsReported(testCase)
            model = testCase.twoEnvironmentsModel();
            model.preferences.environmentIdentifier = 'windows-lab';

            [dataLocations, ~, report] = nansen.config.dloc.dsm2DataLocationModel(model);

            raw = dataLocations(strcmp({dataLocations.Name}, 'raw'));
            testCase.verifyEqual({raw.RootPath.Value}, {'D:\Data\TwoPhoton'})
            processed = dataLocations(strcmp({dataLocations.Name}, 'processed'));
            testCase.verifyEmpty(processed.RootPath)
            isRow = report.Element == "dataLocations[processed].rootStoragePaths";
            testCase.verifyTrue(any(isRow & contains(report.Reason, "has no root path")))
        end

        function testAllRootPathsAreConvertedWithoutActiveEnvironment(testCase)
            model = rmfield(testCase.twoEnvironmentsModel(), 'preferences');

            [dataLocations, ~, report] = nansen.config.dloc.dsm2DataLocationModel(model);

            raw = dataLocations(strcmp({dataLocations.Name}, 'raw'));
            testCase.verifyNumElements(raw.RootPath, 3)
            isRow = report.Element == "dataLocations[raw].rootStoragePaths";
            testCase.verifyEqual(nnz(isRow), 1)
            testCase.verifySubstring(report.Reason(isRow), "(windows-lab, mac-analysis)")
            testCase.verifyFalse(any(report.Element == "dataLocations[processed].rootStoragePaths"), ...
                'The paths of processed name one environment, so none is of another computer.')
        end

        function testLocalPreferencesFileNamesTheActiveEnvironment(testCase)
            % The shared config names mac-analysis; the file next to it
            % holds the preferences of this computer
            import matlab.unittest.fixtures.TemporaryFolderFixture
            folder = testCase.applyFixture(TemporaryFolderFixture).Folder;
            configPath = fullfile(folder, 'two-environments.json');
            copyfile(testCase.twoEnvironmentsFixture(), configPath)
            localPreferences = struct('preferences', struct('environmentIdentifier', 'windows-lab'));
            writelines(jsonencode(localPreferences), fullfile(folder, 'two-environments.local.json'))

            dataLocations = nansen.config.dloc.dsm2DataLocationModel(configPath);

            raw = dataLocations(strcmp({dataLocations.Name}, 'raw'));
            testCase.verifyEqual({raw.RootPath.Value}, {'D:\Data\TwoPhoton'})
        end

        function testFilePatternsAboveSessionLevelAreReported(testCase)
            % A folder per cell above the recording files, with a file
            % pattern of its own
            model = testCase.garadModel();
            layout = model.dataLocations.filesystemSource.entityLayout;
            cellLevel = struct('name', 'cells', 'entityType', 'cell', 'matchPattern', '^\d{6}_\d+$', ...
                'filePatterns', struct('name', 'notes', 'pattern', '^notes\.txt$'));
            model.dataLocations.filesystemSource.entityLayout = {cellLevel, layout};

            [~, variables, report] = nansen.config.dloc.dsm2DataLocationModel(model);

            testCase.verifyEqual({variables.VariableName}, {'abf'})
            testCase.verifyTrue(any(report.Element == "dataLocations[garad].entityLayout[cells].filePatterns"))
            testCase.verifyFalse(any(contains(report.Element, "entityLayout[recording-files].filePatterns") ...
                & contains(report.Reason, "above the session level")), ...
                'The file patterns of the session level are converted.')
        end

        function testRenamedFilePatternIsReported(testCase)
            % A file pattern name may hold a hyphen, a variable name may not
            model = testCase.garadModel();
            model.dataLocations.filesystemSource.entityLayout.filePatterns.name = 'abf-file';

            [~, variables, report] = nansen.config.dloc.dsm2DataLocationModel(model);

            testCase.verifyEqual(variables.VariableName, 'abf_file')
            isRow = report.Element == ...
                "dataLocations[garad].entityLayout[recording-files].filePatterns[abf-file].name";
            testCase.verifyTrue(any(isRow & contains(report.Reason, "'abf_file'")))
            testCase.verifyNotReported("filePatterns[abf].name")
        end

        function testSessionEntityWithoutALevelIsReported(testCase)
            % A cell has no folder or file of its own, so NANSEN could not
            % find it on disk as a session.
            fixture = fullfile(fileparts(fileparts(fileparts(mfilename('fullpath')))), ...
                '+fixture', 'datasetstructure', 'garad-2022.json');
            [dataLocations, ~, report] = nansen.config.dloc.dsm2DataLocationModel( ...
                fixture, SessionEntity="cell");

            testCase.verifyEmpty(dataLocations)
            testCase.verifyTrue(any(contains(report.Reason, "session entity 'cell'")))
        end

        function testRegexBecomesWholeMatch(testCase, regexCase)
            [pattern, isConverted] = ...
                nansen.config.dloc.dsmconversion.convertRegexToWholeMatch(regexCase{1});
            testCase.assertTrue(isConverted)
            value = nansen.config.dloc.DataLocationModel.applyExtractionPattern( ...
                testCase.FileName, 'expr', char(pattern));
            testCase.verifyEqual(value, regexCase{2})
        end

        function testRegexIsRefusedWithAReason(testCase, refusedRegexCase)
            [pattern, isConverted, reason] = ...
                nansen.config.dloc.dsmconversion.convertRegexToWholeMatch(refusedRegexCase{1});
            testCase.verifyFalse(isConverted)
            testCase.verifyEqual(pattern, "")
            testCase.verifySubstring(reason, refusedRegexCase{2})
        end

        function testRefusedRuleReportsWhy(testCase)
            model = testCase.garadModel();
            rules = model.dataLocations.filesystemSource.metadataMapping;
            isRecordingId = strcmp({rules.metadataRef}, 'recording_id');
            rules(isRecordingId).extraction.pattern = '^(?:(\d{6}_\d+[a-z]))\.ABF$';
            model.dataLocations.filesystemSource.metadataMapping = rules;

            [~, ~, report] = nansen.config.dloc.dsm2DataLocationModel(model);

            isRow = report.Element == "dataLocations[garad].metadataMapping[recording_id]";
            testCase.verifyTrue(any(isRow & contains(report.Reason, "inside another group") ...
                & contains(report.Reason, "Session ID is left unset")))
        end

        function testSliceGivesThePythonValue(testCase, sliceCase)
            [mode, input, isConverted] = ...
                nansen.config.dloc.dsmconversion.convertSliceToExtraction(sliceCase{1});
            testCase.assertTrue(isConverted)
            value = nansen.config.dloc.DataLocationModel.applyExtractionPattern( ...
                testCase.FileName, char(mode), char(input));
            testCase.verifyEqual(value, sliceCase{2})
        end

        function testSliceThatNoRuleReproducesIsRefused(testCase, refusedSliceCase)
            [mode, input, isConverted, reason] = ...
                nansen.config.dloc.dsmconversion.convertSliceToExtraction(refusedSliceCase);
            testCase.verifyFalse(isConverted)
            testCase.verifyEqual([mode, input], ["", ""])
            testCase.verifyNotEqual(reason, "")
        end

        function testOnlyTheWholeRangeIsAnIndRule(testCase)
            % NANSEN's ind mode raises an error for an index past the end
            % of a name, so a slice with a bound must not become one.
            for slice = ["0:6", "9:", ":-4", "7:-4", "-3:"]
                mode = nansen.config.dloc.dsmconversion.convertSliceToExtraction(slice);
                testCase.verifyEqual(mode, "expr", slice)
            end
            [mode, input] = nansen.config.dloc.dsmconversion.convertSliceToExtraction(":");
            testCase.verifyEqual([mode, input], ["ind", "1:end"])
        end

        function testFilePatternsBecomeWildcards(testCase)
            convert = @(p) nansen.config.dloc.dsmconversion.convertFilePatternToWildcard(p, "recording_id");

            [expression, fileType, isConverted] = convert("^{recording_id}_meta\.json$");
            testCase.verifyTrue(isConverted)
            testCase.verifyEqual(expression, "^*_meta.json$")
            testCase.verifyEqual(fileType, ".json")

            [~, ~, isConverted] = convert("^{other_id}\.ABF$");
            testCase.verifyFalse(isConverted, 'Only tokens naming the session identity become *.')

            [~, ~, isConverted] = convert("^\d+\.ABF$");
            testCase.verifyFalse(isConverted, '\d has no wildcard equivalent.')
        end

        function testRegexQuantifierIsNotAWildcard(testCase)
            % In a regex, * repeats what precedes it: ^ab*c\.txt$ matches
            % ac.txt but not abxc.txt, which the wildcard ab*c.txt matches.
            convert = @(p) nansen.config.dloc.dsmconversion.convertFilePatternToWildcard(p, "recording_id");
            for pattern = ["^ab*c\.txt$", "^data_+\.csv$", "^{recording_id}*\.ABF$", "^a{2}\.txt$"]
                [~, ~, isConverted] = convert(pattern);
                testCase.verifyFalse(isConverted, pattern)
            end
        end

        function testUnanchoredEndMatchesLongerNames(testCase)
            % A file pattern is searched for anywhere in the name, so a
            % pattern without $ matches names that continue after it.
            convert = @(p) nansen.config.dloc.dsmconversion.convertFilePatternToWildcard(p, "recording_id");

            [expression, fileType] = convert("^{recording_id}_raw");
            testCase.verifyEqual(expression, "^*_raw*$")
            testCase.verifyEqual(fileType, "")

            testCase.verifyEqual(convert("\.ABF"), ".ABF*$")
            testCase.verifyEqual(convert("^{recording_id}.*"), "^*$")
        end
    end
end
