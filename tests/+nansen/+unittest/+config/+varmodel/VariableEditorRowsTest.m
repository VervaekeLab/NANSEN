classdef VariableEditorRowsTest < matlab.unittest.TestCase
%VariableEditorRowsTest The rows of the variable editor follow the variable model
%
%   Covers nansen.config.varmodel.VariableModelUI, which holds a copy of
%   the model's items as its rows. The editor is built in a figure that is
%   not visible, inside a temporary project, because the editor lists the
%   data locations and file adapters of the current project.
%
%   Run tests:
%       runtests('nansen.unittest.config.varmodel.VariableEditorRowsTest')

    methods (TestClassSetup)
        function setupProject(testCase)
            testCase.applyFixture(nansen.fixture.ProjectFixture)
        end
    end

    methods (Test)
        function testVariableIsAddedToRowsMadeWithoutDescription(testCase)
            % An editor that was opened before the field existed holds
            % rows without it, and gets the new class definition when the
            % class file changes while NANSEN is open
            project = nansen.getCurrentProject();
            model = project.VariableModel;
            testCase.assertTrue(startsWith(string(model.FilePath), string(project.FolderPath)))
            model.setData(rmfield(model.Data, 'Description'))

            hFigure = uifigure('Visible', 'off');
            testCase.addTeardown(@delete, hFigure)
            hPanel = uipanel(hFigure, 'Position', [1, 1, 900, 400]);
            editor = nansen.config.varmodel.VariableModelUI(hPanel, ...
                'DataLocationModel', project.DataLocationModel, ...
                'VariableModel', model, 'Data', model.Data);
            numRowsBefore = numel(editor.Data);

            % The new item copies the fields of the mock project's item,
            % which has fields that a default item lacks
            item = model.Data(1);
            item.VariableName = 'AddedOutsideTheEditor';
            item.Uuid = nansen.util.getuuid();
            item.Description = '';
            lastwarn('')
            model.insertItem(item);

            % An error in the editor's listener is given as a warning
            testCase.verifyEmpty(lastwarn())
            testCase.verifyNumElements(editor.Data, numRowsBefore + 1)
            testCase.verifyEqual(editor.Data(end).VariableName, 'AddedOutsideTheEditor')
            testCase.verifyTrue(isfield(editor.Data, 'Description'))
        end
    end
end
