classdef Dsm2DataLocationFilesBelowSessionTest < matlab.unittest.TestCase
%Dsm2DataLocationFilesBelowSessionTest - File patterns on layout levels below the session
%
%   Uses a model of monkey folders with a folder per scanning day (the
%   session), a folder named funct in each day, and run files in it with
%   the file patterns bold (.nii.gz) and sidecar (.json).
%
%   Run tests:
%       runtests('nansen.unittest.config.Dsm2DataLocationFilesBelowSessionTest')

    properties
        Model
    end

    methods (TestClassSetup)
        function loadModel(testCase)
            fixture = fullfile(fileparts(fileparts(fileparts(mfilename('fullpath')))), ...
                '+fixture', 'datasetstructure', 'runs-below-session.json');
            testCase.Model = jsondecode(fileread(fixture));
        end
    end

    methods (Test)
        function testFilePatternsInFixedFolderBecomeVariables(testCase)
            [~, variables] = nansen.config.dloc.dsm2DataLocationModel(testCase.Model);

            testCase.verifyEqual(sort(string({variables.VariableName})), ["bold", "sidecar"])
            testCase.verifyEqual(string({variables.Subfolder}), ["funct", "funct"])
        end

        function testExtensionOfSeveralPartsIsFileType(testCase)
            [~, variables] = nansen.config.dloc.dsm2DataLocationModel(testCase.Model);

            bold = variables(strcmp({variables.VariableName}, 'bold'));
            testCase.verifyEqual(bold.FileType, '.nii.gz')
        end

        function testPatternDescriptionBelowSessionBecomesVariableDescription(testCase)
            [~, variables] = nansen.config.dloc.dsm2DataLocationModel(testCase.Model);

            bold = variables(strcmp({variables.VariableName}, 'bold'));
            testCase.verifyEqual(bold.Description, 'Functional run, NIfTI')
        end

        function testNameInSessionAndFixedFolderIsQualifiedBySubfolder(testCase)
            % A sidecar file in the day folder and one in its funct folder
            model = testCase.Model;
            model.dataLocations.filesystemSource.entityLayout{2}.filePatterns = ...
                {struct('name', 'sidecar', 'pattern', '_day\.json$')};

            [~, variables, report] = nansen.config.dloc.dsm2DataLocationModel(model);

            names = string({variables.VariableName});
            testCase.verifyEqual(sort(names), ["bold", "funct_sidecar", "sidecar"])
            testCase.verifyEqual(variables(names == "funct_sidecar").Subfolder, 'funct')
            testCase.verifyEmpty(variables(names == "sidecar").Subfolder)
            testCase.verifyTrue(any(contains(report.Element, "variables[sidecar]")))
        end

        function testNameInNestedFixedFoldersIsQualifiedBySubfolder(testCase)
            % funct/ and funct/raw/ each hold a NIfTI file. A level has
            % file patterns only when it has an entity type, so each of
            % the two folders is an entity of a type of its own.
            model = testCase.Model;
            entityType = @(name) {struct('name', name, 'identifierRef', [name '_name'])};
            model.entityTypes = [model.entityTypes(1:2); entityType('functional'); ...
                entityType('unprocessed'); model.entityTypes(3)];
            definition = @(name, owner) struct('name', name, 'dataType', 'string', 'ofEntity', owner);
            model.metadataDefinitions.functional_name = definition('functional_name', 'functional');
            model.metadataDefinitions.unprocessed_name = definition('unprocessed_name', 'unprocessed');

            layout = model.dataLocations.filesystemSource.entityLayout(:);
            nifti = {struct('name', 'nifti', 'pattern', '\.nii$')};
            layout{3}.entityType = 'functional';
            layout{3}.filePatterns = nifti;
            raw = struct('name', 'raw-folder', 'entityType', 'unprocessed', 'isVariable', false, ...
                'fixedName', 'raw', 'filePatterns', {nifti});
            model.dataLocations.filesystemSource.entityLayout = [layout(1:3); {raw}; layout(4:end)];

            [~, variables] = nansen.config.dloc.dsm2DataLocationModel(model);

            names = string({variables.VariableName});
            testCase.verifyEqual(sort(names(contains(names, "nifti"))), ["funct_nifti", "funct_raw_nifti"])
            testCase.verifyEqual(variables(names == "funct_raw_nifti").Subfolder, 'funct/raw')
        end

        function testSeveralFilesPerSessionIsReported(testCase)
            [~, ~, report] = nansen.config.dloc.dsm2DataLocationModel(testCase.Model);

            isRunLevel = endsWith(report.Element, "entityLayout[run-files]");
            testCase.verifyTrue(any(isRunLevel & contains(report.Reason, "AmbiguousFileMatch")))
        end

        function testNameRestrictionOfLevelBelowSessionIsReported(testCase)
            % The run level takes files named _run_<n>, while its file
            % pattern bold is every .nii.gz file of the funct folder
            [~, ~, report] = nansen.config.dloc.dsm2DataLocationModel(testCase.Model);

            isRow = report.Element == "dataLocations[fmri].entityLayout[run-files].matchPattern";
            testCase.verifyTrue(any(isRow & contains(report.Reason, "Not applied")))
        end

        function testNameTemplateOfLevelBelowSessionIsReported(testCase)
            % A level of files can give its names by a template instead
            % of a matchPattern
            model = testCase.Model;
            runLevel = rmfield(model.dataLocations.filesystemSource.entityLayout{4}, 'matchPattern');
            runLevel.pathComponentTemplate = 'run_{run_number}.nii.gz';
            model.dataLocations.filesystemSource.entityLayout{4} = runLevel;

            [~, ~, report] = nansen.config.dloc.dsm2DataLocationModel(model);

            isRow = report.Element == "dataLocations[fmri].entityLayout[run-files].pathComponentTemplate";
            testCase.verifyTrue(any(isRow & contains(report.Reason, "Not applied")))
        end

        function testExcludePatternsOfLevelBelowSessionAreReported(testCase)
            model = testCase.Model;
            model.dataLocations.filesystemSource.entityLayout{4}.excludePatterns = {'^mean'};

            [~, ~, report] = nansen.config.dloc.dsm2DataLocationModel(model);

            isRow = report.Element == "dataLocations[fmri].entityLayout[run-files].excludePatterns";
            testCase.verifyTrue(any(isRow & contains(report.Reason, "Not applied")))
        end

        function testLevelOfFilesWithoutFilePatternsIsNotReported(testCase)
            % Without file patterns the level gives no variable, so there
            % is no variable to find several files for.
            model = testCase.Model;
            model.dataLocations.filesystemSource.entityLayout{4} = ...
                rmfield(model.dataLocations.filesystemSource.entityLayout{4}, 'filePatterns');

            [~, variables, report] = nansen.config.dloc.dsm2DataLocationModel(model);

            testCase.verifyEmpty(variables)
            testCase.verifyFalse(any(startsWith(report.Element, "dataLocations[fmri].entityLayout[run-files]")))
        end

        function testLevelsBelowVariableFolderAreDropped(testCase)
            model = testCase.Model;
            layout = model.dataLocations.filesystemSource.entityLayout;
            layout{3} = struct('name', 'protocol-folders', 'matchPattern', '^[a-z]+$');
            model.dataLocations.filesystemSource.entityLayout = layout;

            [~, variables, report] = nansen.config.dloc.dsm2DataLocationModel(model);

            testCase.verifyEmpty(variables)
            testCase.verifyTrue(any(endsWith(report.Element, "entityLayout[run-files]") ...
                & contains(report.Reason, "dropped")))
        end
    end
end
