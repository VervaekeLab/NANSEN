classdef DataLocationModelAppTest < matlab.unittest.TestCase
    %DataLocationModelAppTest Saving the data location model from the editor
    %
    %   nansen.config.dloc.DataLocationModelApp.promptSaveChanges asks
    %   whether unsaved changes should be saved. On "Yes" it calls
    %   CommitValidator with the model, and saves the model only when that
    %   function returns without an error.
    %
    %   The editor is created on a tab group in a hidden figure, which gives
    %   an editor without pages. EditorPageSpy objects take the place of the
    %   pages and report unsaved changes. Three dialog functions are replaced
    %   on the path while the tests run: uiconfirm answers "Yes" without
    %   opening a dialog, uialert stores its message in the figure, and
    %   uiprogressdlg returns a hidden figure. The model is the data location
    %   model of a temporary project.
    %
    %   Run tests:
    %       runtests('nansen.unittest.config.dloc.DataLocationModelAppTest')

    properties (Constant)
        EditedPattern = 'pattern-set-by-test'
        ValidatorMessage = 'Refused by the test.'
    end

    properties
        DataLocationModel
        Editor
        Figure
        Pages (1,3) cell
        NumChangeEvents (1,1) double = 0
        ValidatedModels (1,:) cell = {}
        SavedPatternAtValidation (1,:) char = ''
    end

    methods (TestClassSetup)

        function useTemporaryProject(testCase)
        %useTemporaryProject Get the data location model of a temporary project
            fixture = testCase.applyFixture(nansen.fixture.ProjectFixture());
            project = nansen.getCurrentProject();
            testCase.DataLocationModel = project.DataLocationModel;

            % The tests save the model.
            testCase.fatalAssertTrue( ...
                startsWith(testCase.DataLocationModel.FilePath, fixture.ProjectFolder), ...
                'The data location model is not stored in the temporary project.')
        end

        function replaceDialogFunctions(testCase)
        %replaceDialogFunctions Put stand-ins for three dialog functions on the path
        %
        %   uiconfirm waits for an answer in a modal dialog, and
        %   uiprogressdlg needs a visible figure. The stand-in for
        %   uiprogressdlg returns a hidden figure, because the editor
        %   closes its progress dialogs with close.
            import matlab.unittest.fixtures.PathFixture
            import matlab.unittest.fixtures.TemporaryFolderFixture

            folderFixture = testCase.applyFixture(TemporaryFolderFixture());

            utility.filewrite(fullfile(folderFixture.Folder, 'uiconfirm.m'), ...
                sprintf('function selection = uiconfirm(varargin)\n    selection = ''Yes'';\nend\n'))
            utility.filewrite(fullfile(folderFixture.Folder, 'uialert.m'), ...
                sprintf(['function uialert(figureHandle, message, varargin)\n', ...
                '    setappdata(figureHandle, ''AlertMessage'', message)\nend\n']))
            utility.filewrite(fullfile(folderFixture.Folder, 'uiprogressdlg.m'), ...
                sprintf(['function progressDialog = uiprogressdlg(varargin)\n', ...
                '    progressDialog = figure(''Visible'', ''off'');\nend\n']))

            testCase.applyFixture(PathFixture(folderFixture.Folder));
        end
    end

    methods (TestMethodSetup)

        function createEditor(testCase)
        %createEditor Create an editor with unsaved changes on its first and third page
            model = testCase.DataLocationModel;
            originalData = model.Data;
            testCase.addTeardown(@() testCase.restoreModel(originalData))

            testCase.Figure = uifigure('Visible', 'off');
            testCase.addTeardown(@delete, testCase.Figure)
            tabGroup = uitabgroup(testCase.Figure);

            editor = nansen.config.dloc.DataLocationModelApp( ...
                'DataLocationModel', model, 'TabGroup', tabGroup);
            testCase.addTeardown(@delete, editor)

            for i = 1:3
                testCase.Pages{i} = nansen.unittest.config.dloc.helper.EditorPageSpy();
            end
            testCase.Pages{1}.IsDirty = true;
            testCase.Pages{3}.IsDirty = true;
            editor.UIModule = testCase.Pages;

            addlistener(editor, 'DataLocationModelChanged', ...
                @(~, ~) testCase.countChangeEvent());

            testCase.Editor = editor;
        end
    end

    methods (Test, TestTags="Graphical")

        function testValidatorErrorCancelsSave(testCase)
            testCase.editModel()
            testCase.Editor.CommitValidator = ...
                @(~) error('NANSEN:Test:SaveRefused', testCase.ValidatorMessage);

            wasAborted = testCase.Editor.promptSaveChanges();

            testCase.verifyTrue(wasAborted, 'The editor should stay open.')
            testCase.verifyNotEqual(testCase.readSavedPattern(), testCase.EditedPattern, ...
                'The model file should not be changed.')
            testCase.verifyEqual(testCase.NumChangeEvents, 0)
            testCase.verifyTrue(testCase.Pages{1}.IsDirty)
            testCase.verifyTrue(testCase.Pages{3}.IsDirty)
            testCase.verifyEqual(getappdata(testCase.Figure, 'AlertMessage'), ...
                testCase.ValidatorMessage)
        end

        function testModelIsSavedWhenValidatorPasses(testCase)
            testCase.editModel()
            testCase.Editor.CommitValidator = ...
                @(model) testCase.recordValidation(model);

            wasAborted = testCase.Editor.promptSaveChanges();

            testCase.verifyFalse(wasAborted)
            testCase.verifyEqual(testCase.readSavedPattern(), testCase.EditedPattern)
            testCase.verifyEqual(testCase.NumChangeEvents, 1)
            testCase.verifyFalse(testCase.Pages{1}.IsDirty)
            testCase.verifyFalse(testCase.Pages{3}.IsDirty)
            testCase.verifyFalse(isappdata(testCase.Figure, 'AlertMessage'))
        end

        function testValidatorGetsModelBeforeItIsSaved(testCase)
            testCase.editModel()
            testCase.Editor.CommitValidator = ...
                @(model) testCase.recordValidation(model);

            testCase.Editor.promptSaveChanges();

            testCase.assertNumElements(testCase.ValidatedModels, 1)
            testCase.verifySameHandle(testCase.ValidatedModels{1}, testCase.DataLocationModel)
            testCase.verifyEqual(testCase.Pages{3}.NumModelUpdates, 1, ...
                'The pages should write their values to the model before it is checked.')
            testCase.verifyNotEqual(testCase.SavedPatternAtValidation, testCase.EditedPattern, ...
                'The model file should not be changed before the model is checked.')
        end

        function testModelIsSavedWithoutValidator(testCase)
            testCase.editModel()

            wasAborted = testCase.Editor.promptSaveChanges();

            testCase.verifyFalse(wasAborted)
            testCase.verifyEqual(testCase.readSavedPattern(), testCase.EditedPattern)
            testCase.verifyEqual(testCase.NumChangeEvents, 1)
        end
    end

    methods (Access = private)

        function editModel(testCase)
        %editModel Change a metadata definition of the model in memory
            model = testCase.DataLocationModel;
            definitions = model.Data(1).MetaDataDef;
            definitions(1).StringDetectInput = testCase.EditedPattern;
            model.updateMetaDataDefinitions(definitions, 1)
        end

        function pattern = readSavedPattern(testCase)
        %readSavedPattern Value in the model file of the definition that editModel changes
            savedModel = nansen.config.dloc.DataLocationModel( ...
                testCase.DataLocationModel.FilePath);
            pattern = savedModel.Data(1).MetaDataDef(1).StringDetectInput;
        end

        function restoreModel(testCase, originalData)
            testCase.DataLocationModel.setData(originalData)
            testCase.DataLocationModel.save()
        end

        function recordValidation(testCase, model)
            testCase.ValidatedModels{end+1} = model;
            testCase.SavedPatternAtValidation = testCase.readSavedPattern();
        end

        function countChangeEvent(testCase)
            testCase.NumChangeEvents = testCase.NumChangeEvents + 1;
        end
    end
end
