classdef FunctionBasedFileAdapterTest < matlab.unittest.TestCase
%FunctionBasedFileAdapterTest - Data variables whose file adapter is function-based
%
%   A function-based file adapter is a folder with a fileadapter.json and
%   read and write functions, such as MatFile of the core module. The mock
%   project gets the variable Values, with the adapter MatFile, and a .mat
%   file for it in the first session folder.
%
%   MatFile reads a .mat file as a struct with one field per variable of
%   the file, and writes the fields of a struct as the variables of the
%   file, so the values that are saved and loaded here are structs.
%
%   Run tests:
%       runtests('nansen.unittest.session.FunctionBasedFileAdapterTest')

    properties
        Project
        Session
    end

    methods (TestClassSetup)
        function setupProject(testCase)
            testCase.applyFixture(nansen.fixture.ProjectFixture)
            testCase.Project = nansen.getCurrentProject();

            % The new item copies the fields of the mock project's item,
            % which has fields that a default item lacks
            variableModel = testCase.Project.VariableModel;
            item = variableModel.Data(1);
            item.VariableName = 'Values';
            item.Uuid = nansen.util.getuuid();
            item.DataLocation = 'MockData';
            item.FilePathPattern = '';
            item.FileNameExpression = 'values';
            item.FileType = '.mat';
            item.FileAdapter = 'MatFile';
            item.DataType = '';
            variableModel.insertItem(item);
            variableModel.save()

            testCase.Session = testCase.Project.getSessionObjects( ...
                testCase.Project.MetaTableCatalog.getMasterMetaTable('session').entries.sessionID{1});
            Values = magic(3);
            save(fullfile(testCase.Session.getSessionFolder('MockData'), 'values.mat'), 'Values')
        end
    end

    methods (Test)
        function testInsertedVariableGetsDataTypeOfAdapter(testCase)
            item = testCase.Project.VariableModel.getItem('Values');

            testCase.verifyEqual(item.DataType, 'struct')
        end

        function testModelSavedWithoutDataTypeGetsDataTypeOfAdapter(testCase)
            % A model stored as a mat file is not conformed to the blank
            % item when it is read, so the data type is filled in from
            % the file adapter
            import matlab.unittest.fixtures.TemporaryFolderFixture
            folder = testCase.applyFixture(TemporaryFolderFixture).Folder;
            matFilePath = fullfile(folder, 'variable_model.mat');
            model = nansen.config.varmodel.VariableModel(matFilePath);
            item = model.getDefaultItem('Saved');
            item.FileAdapter = 'MatFile';
            model.insertItem(item);
            model.save()

            S = load(matFilePath);
            S.Data = rmfield(S.Data, 'DataType');
            save(matFilePath, '-struct', 'S')

            reloaded = nansen.config.varmodel.VariableModel(matFilePath);

            testCase.verifyEqual(reloaded.getItem('Saved').DataType, 'struct')
        end

        function testVariableModelCreatesFunctionBasedAdapter(testCase)
            % The file viewer creates the file adapter of a file through
            % the variable model
            variableModel = testCase.Project.VariableModel;
            filePath = fullfile(testCase.Session.getSessionFolder('MockData'), 'values.mat');

            fileAdapterFcn = variableModel.getFileAdapterFcn(variableModel.getItem('Values'));
            fileAdapter = fileAdapterFcn(filePath);

            testCase.verifyInstanceOf(fileAdapter, 'nansen.dataio.DynamicFileAdapter')
            testCase.verifyEqual(fileAdapter.classname(), 'MatFile')
            testCase.verifyEqual(fileAdapter.load().Values, magic(3))
        end

        function testLoadDataReadsWithFunctionBasedAdapter(testCase)
            data = testCase.Session.loadData('Values');

            testCase.verifyEqual(data.Values, magic(3))
        end

        function testSaveDataWritesWithFunctionBasedAdapter(testCase)
            testCase.addTeardown(@() testCase.Session.saveData('Values', struct('Values', magic(3))))

            testCase.Session.saveData('Values', struct('Values', magic(4)))

            data = testCase.Session.loadData('Values');
            testCase.verifyEqual(data.Values, magic(4))
        end
    end
end
