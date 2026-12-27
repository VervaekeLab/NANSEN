classdef ImportDatasetStructureModelTest < matlab.unittest.TestCase
    %ImportDatasetStructureModelTest Import a Dataset Structure Model and detect sessions with NANSEN
    %
    %   Imports the model written for Garad and Lessmann (2022) into data
    %   location and variable models, then asks NANSEN's own session
    %   detection what it finds in a folder laid out like that dataset. The
    %   folder is synthetic: it follows the naming convention in the model,
    %   <yyMMdd>_<slice><repeat>.ABF, with two cells of five repeats, plus
    %   the descriptor, licence and a hidden file that must be skipped.
    %
    %   Run tests:
    %       runtests('nansen.integrationtest.ImportDatasetStructureModelTest')

    properties
        DataFolder char
        Model
        DataLocationModel
        VariableModel
        Report
    end

    methods (TestClassSetup)
        function setupProject(testCase)
            testCase.applyFixture(nansen.fixture.ProjectFixture)
        end
    end

    methods (TestMethodSetup)
        function importGarad(testCase)
            import matlab.unittest.fixtures.TemporaryFolderFixture
            root = testCase.applyFixture(TemporaryFolderFixture).Folder;

            testCase.DataFolder = fullfile(root, 'garad-2022');
            mkdir(testCase.DataFolder)
            fileNames = [ ...
                compose("170518_1%s.ABF", ["a", "b", "c", "d", "e"]), ...
                compose("170519_2%s.ABF", ["a", "b", "c", "d", "e"]), ...
                "EBRAINS-datadescriptor_garad.pdf", "Licence-CC-BY.pdf", ".DS_Store"];
            for fileName = fileNames
                fclose(fopen(fullfile(testCase.DataFolder, fileName), 'w'));
            end

            fixture = fullfile(fileparts(fileparts(mfilename('fullpath'))), ...
                '+fixture', 'datasetstructure', 'garad-2022.json');
            dsm = jsondecode(fileread(fixture));
            dsm.dataLocations.filesystemSource.rootStoragePaths.path = testCase.DataFolder;
            testCase.Model = dsm;

            configFolder = fullfile(root, 'configurations');
            mkdir(configFolder)
            dataLocationPath = fullfile(configFolder, 'datalocation_settings.json');
            variablePath = fullfile(configFolder, 'filepath_settings.json');

            testCase.Report = nansen.config.dloc.importDatasetStructureModel(dsm, ...
                nansen.config.dloc.DataLocationModel(dataLocationPath), ...
                nansen.config.varmodel.VariableModel(variablePath));

            % Read both back, as a project would on its next start
            testCase.DataLocationModel = nansen.config.dloc.DataLocationModel(dataLocationPath);
            testCase.VariableModel = nansen.config.varmodel.VariableModel(variablePath);
        end
    end

    methods (Access = private)
        function [dataLocationModel, variableModel, sessionRoot] = importTwoEnvironments(testCase)
        %importTwoEnvironments Import the model with root paths for two environments
        %
        %   The two root paths that the data location raw has for the
        %   active environment, mac-analysis, are replaced by folders that
        %   exist: sessionRoot, with two session folders, and an empty
        %   folder for the mirror. Both models are read back from disk.
            import matlab.unittest.fixtures.TemporaryFolderFixture
            root = testCase.applyFixture(TemporaryFolderFixture).Folder;

            sessionRoot = fullfile(root, 'TwoPhoton');
            mkdir(fullfile(sessionRoot, 'm110-20250523-001'))
            mkdir(fullfile(sessionRoot, 'm111-20250524-001'))
            mirrorRoot = fullfile(root, 'Mirror');
            mkdir(mirrorRoot)

            fixture = fullfile(fileparts(fileparts(mfilename('fullpath'))), ...
                '+fixture', 'datasetstructure', 'two-environments.json');
            modelText = fileread(fixture);
            modelText = strrep(modelText, '"/Volumes/DATA/TwoPhoton"', jsonencode(sessionRoot));
            modelText = strrep(modelText, '"/Volumes/MIRROR/TwoPhoton"', jsonencode(mirrorRoot));
            dsm = jsondecode(modelText);

            dataLocationPath = fullfile(root, 'datalocation_settings.json');
            variablePath = fullfile(root, 'filepath_settings.json');
            nansen.config.dloc.importDatasetStructureModel(dsm, ...
                nansen.config.dloc.DataLocationModel(dataLocationPath), ...
                nansen.config.varmodel.VariableModel(variablePath));

            dataLocationModel = nansen.config.dloc.DataLocationModel(dataLocationPath);
            variableModel = nansen.config.varmodel.VariableModel(variablePath);
        end

        function paths = sessionPaths(testCase)
            sessionFolders = nansen.dataio.session.listSessionFolders( ...
                testCase.DataLocationModel, 'garad');
            paths = reshape(sessionFolders.garad, 1, []);
        end
    end

    methods (Test)

        function testImportedModelsLoadFromDisk(testCase)
            % The only data location is read-only, so the model has no
            % default data location, and it loads without one.
            testCase.verifyEqual(testCase.DataLocationModel.DataLocationNames, {'garad'})
            testCase.verifyEmpty(testCase.DataLocationModel.DefaultDataLocation)
            testCase.verifyEqual(testCase.VariableModel.getItem('abf').FileType, '.ABF')
        end

        function testEachAbfFileIsASession(testCase)
            paths = testCase.sessionPaths();

            testCase.verifyNumElements(paths, 10, ...
                'The descriptor, licence and hidden file must not be sessions.')

            [~, names, extensions] = fileparts(paths);
            testCase.verifyEqual(unique(extensions), {'.ABF'})
            testCase.verifyEqual(sort(names), ...
                sort(cellstr([compose("170518_1%s", ["a" "b" "c" "d" "e"]), ...
                              compose("170519_2%s", ["a" "b" "c" "d" "e"])])))
        end

        function testSessionAndSubjectIdsComeFromTheFileNames(testCase)
            model = testCase.DataLocationModel;
            index = model.getItemIndex('garad');
            paths = testCase.sessionPaths();

            sessionIds = cellfun(@(p) model.getSessionID(p, index), paths, 'UniformOutput', false);
            subjectIds = cellfun(@(p) model.getSubjectID(p, index), paths, 'UniformOutput', false);

            [~, names] = fileparts(paths);
            testCase.verifyEqual(sessionIds, names, ...
                'The session id is the file name without its extension.')
            testCase.verifyEqual(unique(subjectIds), {'170518_1', '170519_2'}, ...
                'The subject is the cell: the date and slice number.')
        end

        function testExperimentDateIsParsed(testCase)
            model = testCase.DataLocationModel;
            paths = testCase.sessionPaths();
            firstPath = paths{contains(paths, '170518_1a')};

            experimentDate = model.getDate(firstPath, model.getItemIndex('garad'));

            testCase.verifyEqual([year(experimentDate), month(experimentDate), day(experimentDate)], ...
                [2017, 5, 18])
        end

        function testSessionsAreMatchedOnePerFile(testCase)
            sessionFolders = nansen.dataio.session.listSessionFolders(testCase.DataLocationModel, 'all');
            matched = nansen.dataio.session.matchSessionFolders(testCase.DataLocationModel, sessionFolders);

            testCase.verifyNumElements(matched, 10, ...
                'Grouping by session id must not merge the repeats of a cell.')
        end

        function testSessionsAreFoundUnderRootPathOfActiveEnvironment(testCase)
            % The data location raw has a root path for another
            % environment, which does not exist on this computer.
            [dataLocationModel, ~, sessionRoot] = testCase.importTwoEnvironments();

            sessionFolders = nansen.dataio.session.listSessionFolders(dataLocationModel, 'raw');

            testCase.verifyEqual(sort(sessionFolders.raw), ...
                sort(fullfile(sessionRoot, {'m110-20250523-001', 'm111-20250524-001'})))
        end

        function testEachVariableIsLinkedToItsOwnDataLocation(testCase)
            [dataLocationModel, variableModel] = testCase.importTwoEnvironments();

            testCase.verifyEqual(variableModel.getItem('acquisition_config').DataLocationUuid, ...
                dataLocationModel.getDataLocation('raw').Uuid)
            testCase.verifyEqual(variableModel.getItem('processing_log').DataLocationUuid, ...
                dataLocationModel.getDataLocation('processed').Uuid)
        end

        function testVariableIsLinkedToItsDataLocation(testCase)
            variable = testCase.VariableModel.getItem('abf');
            dataLocation = testCase.DataLocationModel.getDataLocation('garad');

            testCase.verifyEqual(variable.DataLocationUuid, dataLocation.Uuid, ...
                'Adding the data location assigns a new uuid; the variable must follow it.')
        end

        function testVariableFindsTheSessionsFile(testCase)
            % A session stored as a file shares its folder with every other
            % session. NANSEN narrows the folder to the files containing
            % the session id, as done here.
            fileName = testCase.VariableModel.lookForFile(testCase.DataFolder, 'abf', ...
                'FilterFcn', @(names) contains(names, '170519_2c'));

            testCase.verifyEqual(fileName, '170519_2c.ABF')
        end

        function testImportingAgainChangesNothing(testCase)
            % Every name of the model is in the project after the first
            % import, so the second one raises before it adds anything.
            testCase.verifyError(@() nansen.config.dloc.importDatasetStructureModel(testCase.Model, ...
                testCase.DataLocationModel, testCase.VariableModel), ...
                'NANSEN:ImportDatasetStructureModel:NameExists')

            testCase.verifyEqual(testCase.DataLocationModel.NumDataLocations, 1)
            testCase.verifyEqual(sum(strcmp(testCase.VariableModel.VariableNames, 'abf')), 1)
        end

        function testReportIsReturned(testCase)
            testCase.verifyClass(testCase.Report, 'table')
            testCase.verifyTrue(any(contains(testCase.Report.Element, "slice_number")))
        end

        function testCompositeIdentityKeepsSessionsOfSubjectsApart(testCase)
            % Day numbers restart in each experiment and each monkey has a
            % day 1, so a Session ID made of the day alone would merge
            % four scanning days into one session.
            import matlab.unittest.fixtures.TemporaryFolderFixture
            root = testCase.applyFixture(TemporaryFolderFixture).Folder;
            dataFolder = fullfile(root, 'scanning');
            for experiment = ["PRE_stim", "POST_stim"]
                for monkey = ["m1", "m2"]
                    dayFolder = fullfile(dataFolder, experiment, monkey, 'd1');
                    mkdir(dayFolder)
                    fclose(fopen(fullfile(dayFolder, 'run_1.nii'), 'w'));
                end
            end

            dsm = jsondecode(fileread(fullfile(fileparts(fileparts(mfilename('fullpath'))), ...
                '+fixture', 'datasetstructure', 'scanning-days.json')));
            dsm.dataLocations.filesystemSource.rootStoragePaths.path = dataFolder;

            configFolder = fullfile(root, 'configurations');
            mkdir(configFolder)
            dataLocationPath = fullfile(configFolder, 'datalocation_settings.json');
            nansen.config.dloc.importDatasetStructureModel(dsm, ...
                nansen.config.dloc.DataLocationModel(dataLocationPath), ...
                nansen.config.varmodel.VariableModel(fullfile(configFolder, 'filepath_settings.json')));
            model = nansen.config.dloc.DataLocationModel(dataLocationPath);

            sessionFolders = nansen.dataio.session.listSessionFolders(model, 'all');
            [~, sessionIds] = nansen.dataio.session.matchSessionFolders(model, sessionFolders);

            testCase.verifyEqual(sort(string(sessionIds(:)')), ...
                ["POST_stim_m1_d1", "POST_stim_m2_d1", "PRE_stim_m1_d1", "PRE_stim_m2_d1"])
        end
    end
end
