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
        % The forms of a quantifier in braces in a file pattern
        braceQuantifier = struct('exact', "{2}", 'range', "{1,3}", 'atLeast', "{2,}", 'atMost', "{,3}")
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
        % Count fields of a file pattern, the field that decides, and
        % whether they let a session have several matching files
        countCase = struct( ...
            'noCardinality', {{{}, "cardinality", true}}, ...
            'cardinalityOne', {{{'cardinality', 'one'}, "cardinality", false}}, ...
            'cardinalityMany', {{{'cardinality', 'many'}, "cardinality", true}}, ...
            'maxCountThree', {{{'maxCount', 3}, "maxCount", true}}, ...
            'maxCountOne', {{{'maxCount', 1}, "maxCount", false}})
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

        function sessionId = sessionIdOf(~, rule, sessionFolder, numLevels)
        %sessionIdOf Run a converted Session ID rule the way NANSEN does
            joinedNames = nansen.config.dloc.DataLocationModel.combineFolderNamesFromPath( ...
                sessionFolder, rule.SubfolderLevel, numLevels, rule.Separator);
            sessionId = nansen.config.dloc.DataLocationModel.applyExtractionPattern( ...
                joinedNames, rule.StringDetectMode, rule.StringDetectInput);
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

        function testVariableWithoutPatternDescriptionHasEmptyDescription(testCase)
            testCase.verifyEqual(testCase.Variables.Description, '')
        end

        function testPatternDescriptionBecomesVariableDescription(testCase)
            fixture = fullfile(fileparts(fileparts(fileparts(mfilename('fullpath')))), ...
                '+fixture', 'datasetstructure', 'garad-2022.json');
            dsm = jsondecode(fileread(fixture));
            description = "One repetition of the excitability protocol, membrane potential in mV";
            dsm.dataLocations.filesystemSource.entityLayout(1).filePatterns.description = description;

            [~, variables] = nansen.config.dloc.dsm2DataLocationModel(dsm);

            testCase.verifyEqual(variables.Description, char(description))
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
            convert = @(p) nansen.config.dloc.dsmconversion.convertFilePatternToWildcard( ...
                p, ["recording_id", "cell_id"]);

            [expression, fileType, isConverted, isApproximate] = convert("^{recording_id}_meta\.json$");
            testCase.verifyTrue(isConverted)
            testCase.verifyFalse(isApproximate)
            testCase.verifyEqual(expression, "^*_meta.json$")
            testCase.verifyEqual(fileType, ".json")

            [expression, ~, isConverted] = convert("^{cell_id}_{recording_id}\.ABF$");
            testCase.verifyTrue(isConverted, 'A token naming an ancestor identity becomes * too.')
            testCase.verifyEqual(expression, "^*_*.ABF$")

            [~, ~, isConverted] = convert("^{other_id}\.ABF$");
            testCase.verifyFalse(isConverted, 'Tokens naming other fields have no wildcard equivalent.')

            [expression, ~, ~, isApproximate] = convert("^.*\.ABF$");
            testCase.verifyEqual(expression, "^*.ABF$")
            testCase.verifyFalse(isApproximate, '.* is any text, as * is.')
        end

        function testCharacterClassesAreApproximated(testCase)
            % NANSEN passes the expression to dir, whose only wildcard is *.
            convert = @(p) nansen.config.dloc.dsmconversion.convertFilePatternToWildcard(p, "session_id");
            cases = { ...
                "^TT\d+\.ntt$", "^TT*.ntt$"; ...
                "_ch\d+_\d+\.dat$", "_ch*_*.dat$"; ...
                "_feature_[A-Za-z0-9]+\.fd$", "_feature_*.fd$"; ...
                "_{session_id}__\d{4}-\d{2}-\d{2}\.pkl$", "_*__*-*-*.pkl$"; ...
                "^{session_id}\.eeg\d?$", "^*.eeg*$"};
            for i = 1:height(cases)
                [expression, ~, isConverted, isApproximate] = convert(cases{i, 1});
                testCase.verifyTrue(isConverted, cases{i, 1})
                testCase.verifyTrue(isApproximate, cases{i, 1})
                testCase.verifyEqual(expression, cases{i, 2}, cases{i, 1})
            end
        end

        function testTokenAfterApproximatedElementIsNotAQuantifier(testCase)
            % Braces with a name are a token, also after a . or a class
            convert = @(p) nansen.config.dloc.dsmconversion.convertFilePatternToWildcard(p, "session_id");

            [~, ~, isConverted] = convert("^{session_id}.{run_number}\.nii$");
            testCase.verifyFalse(isConverted, 'run_number names no identity field of the session.')

            [expression, ~, isConverted] = convert("^sub\d{2}.{session_id}\.nii$");
            testCase.verifyTrue(isConverted)
            testCase.verifyEqual(expression, "^sub*.nii$")
        end

        function testEveryQuantifierFormAfterAClassIsSkipped(testCase, braceQuantifier)
            % Braces with digits and at most one comma are a quantifier
            expression = nansen.config.dloc.dsmconversion.convertFilePatternToWildcard( ...
                "^TT\d" + braceQuantifier + "\.ntt$", "session_id");

            testCase.verifyEqual(expression, "^TT*.ntt$")
        end

        function testApproximationMatchingEveryFileIsRefused(testCase)
            [expression, ~, isConverted] = nansen.config.dloc.dsmconversion.convertFilePatternToWildcard( ...
                "^{session_id}\.\d$", "session_id");
            testCase.verifyFalse(isConverted, '^*.*$ would match every file in the folder.')
            testCase.verifyEqual(expression, "")
        end

        function testRepeatedPatternNamesAreQualifiedByLocation(testCase)
            % A file pattern name is unique within a level, but a NANSEN
            % variable name is unique within a project. Two locations that
            % hold the same recording in two formats both name their
            % pattern "original".
            [~, variables, report] = nansen.config.dloc.dsm2DataLocationModel( ...
                jsondecode(twoFormatModel()));

            names = string({variables.VariableName});
            testCase.verifyEqual(sort(names), ["igor_original", "notes", "nwb_original"])
            testCase.verifyEqual(variables(names == "igor_original").DataLocation, 'igor')
            testCase.verifyEqual(variables(names == "nwb_original").FileNameExpression, '.nwb$')
            testCase.verifyTrue(any(contains(report.Element, "variables[original]")))
            testCase.verifyFalse(any(contains(report.Element, "variables[notes]")), ...
                'A name used in one location keeps its name.')
        end

        function testCompositeSessionIdJoinsLevelNames(testCase)
            % Day numbers restart in each experiment, so a scanning day is
            % identified by the experiment and the day, within its monkey.
            [dataLocations, ~, report] = nansen.config.dloc.dsm2DataLocationModel( ...
                jsondecode(scanningDayModel()), SessionEntity="scanning_day");
            association = dataLocations(strcmp({dataLocations.Name}, 'association'));

            rule = association.MetaDataDef(strcmp({association.MetaDataDef.VariableName}, 'Session ID'));
            testCase.verifyEqual(rule.SubfolderLevel, [1 2 3], ...
                'The experiment level, the monkey level (an ancestor) and the day level.')
            testCase.verifyEqual(rule.Separator, '_')

            sessionId = testCase.sessionIdOf(rule, fullfile('data', 'association', 'PRE_stim', 'm1', 'd1'), 3);
            testCase.verifyEqual(sessionId, 'PRE_stim_m1_d1')
            testCase.verifyTrue(any(contains(report.Reason, "the Session ID joins the names of levels")))
            testCase.verifyFalse(any(contains(report.Reason, "NANSEN needs a single id field")))
        end

        function testFixedPartOfCompositeIdentityIsLeftOut(testCase)
            % The localizer has no experiment level; a fixed rule gives the
            % experiment, and the Session ID is made of the other levels.
            [dataLocations, ~, report] = nansen.config.dloc.dsm2DataLocationModel( ...
                jsondecode(scanningDayModel()), SessionEntity="scanning_day");
            localizer = dataLocations(strcmp({dataLocations.Name}, 'localizer'));

            rule = localizer.MetaDataDef(strcmp({localizer.MetaDataDef.VariableName}, 'Session ID'));
            testCase.verifyEqual(rule.SubfolderLevel, [1 2])
            testCase.verifyEqual(testCase.sessionIdOf(rule, fullfile('data', 'localizer', 'm2', 'd1'), 2), 'm2_d1')
            testCase.verifyTrue(any(contains(report.Element, "dataLocations[localizer].metadataMapping[experiment]")))
        end

        function testCompositeIdentityOfFixedPartsOnlyIsReported(testCase)
            % The session level is the only level and both parts of the
            % identity are fixed, so no folder name is left to join
            model = jsondecode(scanningDayModel());
            localizer = model.dataLocations(2);
            localizer.filesystemSource.entityLayout = localizer.filesystemSource.entityLayout(2);
            fixed = @(key, value) struct('metadataRef', key, 'extraction', struct('method', 'fixed', 'value', value));
            localizer.filesystemSource.metadataMapping = {fixed('experiment', 'localizer'), fixed('day_number', '1')};
            model.dataLocations = localizer;

            [dataLocations, ~, report] = nansen.config.dloc.dsm2DataLocationModel(model, ...
                SessionEntity="scanning_day");

            rule = dataLocations.MetaDataDef(strcmp({dataLocations.MetaDataDef.VariableName}, 'Session ID'));
            testCase.verifyEmpty(rule.SubfolderLevel)
            isRow = report.Element == "dataLocations[localizer].metadataMapping[experiment, day_number]";
            testCase.verifyTrue(any(isRow & contains(report.Reason, "the Session ID is left unset")))
        end

        function testUnreadablePartOfCompositeIdentityIsReportedOnce(testCase)
            % Without a rule for the experiment, the Session ID is left
            % unset, and the report gives that reason only
            model = replace(scanningDayModel(), '"metadataRef":"experiment"', '"metadataRef":"protocol"');

            [~, ~, report] = nansen.config.dloc.dsm2DataLocationModel(jsondecode(model), ...
                SessionEntity="scanning_day");

            isAssociation = startsWith(report.Element, "dataLocations[association]");
            testCase.verifyTrue(any(isAssociation & contains(report.Reason, "No extraction rule for this part")))
            testCase.verifyFalse(any(contains(report.Reason, "NANSEN needs a single id field")))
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

        function testFileTypeIsTheExtensionOfThePattern(testCase)
            convert = @(p) nansen.config.dloc.dsmconversion.convertFilePatternToWildcard(p, "session_id");
            cases = { ...
                "\.7z$", ".7z"; ...
                "^{session_id}\.ome\.tif$", ".ome.tif"; ...
                "\.nii\.gz$", ".nii.gz"; ...
                "^v1\.2\.txt$", ".txt"};
            for i = 1:height(cases)
                [~, fileType] = convert(cases{i, 1});
                testCase.verifyEqual(fileType, cases{i, 2}, cases{i, 1})
            end
        end

        function testFileAdapterOfTheLongestSupportedEnding(testCase)
            adapters = struct( ...
                'FileAdapterName', {'Tiff', 'Gzip', 'NIfTI', 'SevenZip'}, ...
                'SupportedFileTypes', {{'tif', 'tiff'}, {'gz'}, {'nii', 'nii.gz'}, {'.7z'}});
            adapterFor = @(fileType) nansen.config.dloc.dsmconversion.findFileAdapterName(fileType, adapters);

            testCase.verifyEqual(adapterFor(".ome.tif"), "Tiff", 'No adapter has ome.tif, so tif decides.')
            testCase.verifyEqual(adapterFor(".nii.gz"), "NIfTI", 'nii.gz is a longer ending than gz.')
            testCase.verifyEqual(adapterFor(".TIF"), "Tiff")
            testCase.verifyEqual(adapterFor(".7z"), "SevenZip")
            testCase.verifyEqual(adapterFor(".ap.bin"), "")
            testCase.verifyEqual(adapterFor(""), "")
        end

        function testPatternThatAllowsSeveralFilesIsReported(testCase, countCase)
            [countFields, decidingField, isReported] = countCase{:};
            model = testCase.garadModel();
            abf = rmfield(model.dataLocations.filesystemSource.entityLayout.filePatterns, 'cardinality');
            for j = 1:2:numel(countFields)
                abf.(countFields{j}) = countFields{j+1};
            end
            model.dataLocations.filesystemSource.entityLayout.filePatterns = abf;

            [~, ~, report] = nansen.config.dloc.dsm2DataLocationModel(model);

            element = "dataLocations[garad].entityLayout[recording-files].filePatterns[abf]." + decidingField;
            testCase.verifyEqual(any(report.Element == element), isReported)
        end

        function testCompositeIdentityOfFilesIsRefused(testCase)
            % Joining whole file names would make each file a session, with
            % its extension in the Session ID.
            model = jsondecode(scanningDayModel());
            model.dataLocations(1).filesystemSource.entityLayout{3}.fileSystemType = 'file';

            [dataLocations, ~, report] = nansen.config.dloc.dsm2DataLocationModel(model, ...
                SessionEntity="scanning_day");
            association = dataLocations(strcmp({dataLocations.Name}, 'association'));

            rule = association.MetaDataDef(strcmp({association.MetaDataDef.VariableName}, 'Session ID'));
            testCase.verifyEmpty(rule.SubfolderLevel)
            isAssociation = startsWith(report.Element, "dataLocations[association].metadataMapping");
            testCase.verifyTrue(any(isAssociation & contains(report.Reason, "level of files")))
        end

        function testJoinedSessionIdsMatchAcrossLocationsOnlyOnTheSameLevels(testCase)
            % The association joins experiment, monkey and day, and the
            % localizer joins monkey and day, so their Session IDs differ.
            [~, ~, report] = nansen.config.dloc.dsm2DataLocationModel( ...
                jsondecode(scanningDayModel()), SessionEntity="scanning_day");

            testCase.verifyTrue(any(report.Element == "dataLocations" & contains(report.Reason, "same order")))
            testCase.verifyFalse(any(testCase.Report.Element == "dataLocations"), ...
                'A model with one data location has no sessions to match across locations.')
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

function text = scanningDayModel()
%scanningDayModel Scanning days of monkeys in two experiments, numbered from 1 in each
    mapping = @(key, extraction) struct('metadataRef', key, 'extraction', extraction);
    fromLevel = @(method, pattern, level) struct('method', method, 'pattern', pattern, 'entityLayoutLevel', level);
    level = @(name, entityType, pattern) struct('name', name, 'entityType', entityType, 'matchPattern', pattern);
    location = @(name, layout, rules) struct( ...
        'identifier', name, 'displayName', name, 'dataCategory', 'raw', 'sourceType', 'filesystem', ...
        'filesystemSource', struct( ...
            'rootStoragePaths', {{struct('identifier', 'main', 'path', ['/data/' name])}}, ...
            'entityLayout', {layout}, 'metadataMapping', {rules}));
    dayRules = {mapping('subject_id', fromLevel('substring', ':', 'monkeys')), ...
                mapping('day_number', fromLevel('regex', '^d(\d+)$', 'days'))};
    association = location('association', ...
        {struct('name', 'experiments', 'matchPattern', '^(PRE|POST)_stim$'), ...
         level('monkeys', 'subject', '^m\d+$'), level('days', 'scanning_day', '^d\d+$')}, ...
        [{mapping('experiment', fromLevel('substring', ':', 'experiments'))}, dayRules]);
    localizer = location('localizer', ...
        {level('monkeys', 'subject', '^m\d+$'), level('days', 'scanning_day', '^d\d+$')}, ...
        [{mapping('experiment', struct('method', 'fixed', 'value', 'localizer'))}, dayRules]);
    model = struct( ...
        'schemaVersion', '0.1.0', ...
        'entityTypes', {{struct('name', 'subject', 'identifierRef', 'subject_id'), ...
                         struct('name', 'scanning_day', 'identifierRefs', {{'experiment'; 'day_number'}})}}, ...
        'metadataDefinitions', struct( ...
            'subject_id', struct('name', 'subject_id', 'dataType', 'string', 'ofEntity', 'subject'), ...
            'experiment', struct('name', 'experiment', 'dataType', 'string', 'ofEntity', 'scanning_day'), ...
            'day_number', struct('name', 'day_number', 'dataType', 'integer', 'ofEntity', 'scanning_day')), ...
        'dataLocations', {{association, localizer}});
    text = jsonencode(model);
end

function text = twoFormatModel()
%twoFormatModel A cell folder per location, the recording as Igor Pro in one and NWB in the other
    location = @(name, extension, extraPattern) struct( ...
        'identifier', name, 'displayName', name, 'dataCategory', 'raw', 'sourceType', 'filesystem', ...
        'filesystemSource', struct( ...
            'rootStoragePaths', {{struct('identifier', 'main', 'path', ['/data/' name])}}, ...
            'entityLayout', {{struct('name', 'cells', 'entityType', 'cell', 'matchPattern', '^cell\d+$', ...
                'filePatterns', {[{struct('name', 'original', 'pattern', ['\.' extension '$'])}, extraPattern]})}}, ...
            'metadataMapping', {{struct('metadataRef', 'cell_id', ...
                'extraction', struct('method', 'substring', 'pattern', ':', 'entityLayoutLevel', 'cells'))}}));
    model = struct( ...
        'schemaVersion', '0.1.0', ...
        'entityTypes', {{struct('name', 'cell', 'identifierRef', 'cell_id')}}, ...
        'metadataDefinitions', struct('cell_id', ...
            struct('name', 'cell_id', 'dataType', 'string', 'ofEntity', 'cell')), ...
        'dataLocations', {{location('igor', 'pxp', {}), ...
                           location('nwb', 'nwb', {struct('name', 'notes', 'pattern', '\.txt$')})}});
    text = jsonencode(model);
end
