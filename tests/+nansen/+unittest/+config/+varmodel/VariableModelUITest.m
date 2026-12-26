classdef VariableModelUITest < matlab.unittest.TestCase
%VariableModelUITest The table for editing data variables
%
%   Covers the file type of a row in nansen.config.varmodel.VariableModelUI
%   when its file name expression changes. The table lists the file types
%   of the files that the expression finds in the first session folder of
%   the row's data location.
%
%   The tests run inside a temporary project, whose MockData data location
%   has session folders on disk, and build the table in a hidden figure.
%   Each test uses a variable model stored in its own temporary folder,
%   with one variable of the file type .nwb whose expression is the name
%   of the first session folder.
%
%   Run tests:
%       runtests('nansen.unittest.config.varmodel.VariableModelUITest')

    properties (Constant, Access = private)
        DataLocationName = 'MockData'
        VariableName = 'SessionNwb'
        FileType = '.nwb'
    end

    properties (Access = private)
        Table
        ExpressionField
        MatchingExpression
    end

    properties (TestParameter)
        % Expressions that find no file in the session folder
        ExpressionWithoutFile = struct( ...
            'Placeholder', '{sessionID}', ...
            'PlaceholderWithText', '{subjectID}_{sessionID}_recording', ...
            'NoMatch', 'no_file_has_this_name')
    end

    methods (TestClassSetup)
        function useTemporaryProject(testCase)
            testCase.applyFixture(nansen.fixture.ProjectFixture())
        end
    end

    methods (TestMethodSetup)
        function createTable(testCase)
        %createTable Show one .nwb variable in a table in a hidden figure
            import matlab.unittest.fixtures.TemporaryFolderFixture

            dataLocationModel = nansen.getCurrentProject().DataLocationModel;

            sessionFolders = dataLocationModel.listDataFolders( ...
                testCase.DataLocationName, "FolderType", "Session");
            sessionFolder = sessionFolders{1};
            [~, testCase.MatchingExpression] = fileparts(sessionFolder);

            filePath = fullfile(sessionFolder, [testCase.MatchingExpression, testCase.FileType]);
            fclose( fopen(filePath, 'w') );
            testCase.addTeardown(@() delete(filePath))

            fixture = testCase.applyFixture(TemporaryFolderFixture);
            modelFilePath = fullfile(fixture.Folder, 'variable_model.mat');
            variableModel = nansen.config.varmodel.VariableModel(modelFilePath);
            testCase.assertEqual(string(variableModel.FilePath), string(modelFilePath))

            item = variableModel.getDefaultItem(testCase.VariableName);
            item.IsCustom = true;
            item.DataLocation = testCase.DataLocationName;
            item.FileNameExpression = testCase.MatchingExpression;
            item.FileType = testCase.FileType;
            variableModel.insertItem(item)

            hFigure = uifigure('Visible', 'off');
            testCase.addTeardown(@() delete(hFigure))
            hPanel = uipanel(hFigure, 'Position', [20, 20, 700, 400]);

            testCase.Table = nansen.config.varmodel.VariableModelUI(hPanel, ...
                'DataLocationModel', dataLocationModel, ...
                'VariableModel', variableModel, ...
                'Data', variableModel.Data);
            testCase.addTeardown(@() delete(testCase.Table))

            testCase.ExpressionField = findall(hFigure, ...
                'Type', 'uieditfield', 'Value', testCase.MatchingExpression);
            testCase.assertNumElements(testCase.ExpressionField, 1)
            testCase.assertEqual(testCase.getFileType(), testCase.FileType)
        end
    end

    methods (Test)

        function testExpressionWithoutFileKeepsFileType(testCase, ExpressionWithoutFile)
        %testExpressionWithoutFileKeepsFileType The row keeps a file type that is not a default
        %   An expression with placeholders finds no file, because the
        %   search has no session to take the values from.
            testCase.enterExpression(ExpressionWithoutFile)

            testCase.verifyEqual(testCase.getFileType(), testCase.FileType)
        end

        function testMatchingExpressionKeepsFileType(testCase)
            testCase.enterExpression('{sessionID}')
            testCase.enterExpression(testCase.MatchingExpression)

            testCase.verifyEqual(testCase.getFileType(), testCase.FileType)
        end
    end

    methods (Access = private)

        function enterExpression(testCase, expression)
        %enterExpression Set the expression of the row as a user edit does
            testCase.ExpressionField.Value = expression;
            testCase.ExpressionField.ValueChangedFcn(testCase.ExpressionField, [])
        end

        function fileType = getFileType(testCase)
        %getFileType The file type the table would save for the variable
            variables = testCase.Table.getUpdatedTableData();
            isVariable = strcmp({variables.VariableName}, testCase.VariableName);
            testCase.assertEqual(nnz(isVariable), 1)

            fileType = variables(isVariable).FileType;
        end
    end
end
