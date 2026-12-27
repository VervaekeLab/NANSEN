classdef VariableDescriptionTest < matlab.unittest.TestCase
%VariableDescriptionTest - The Description field of data variables
%
%   Items, such as those of module templates, can lack fields that the
%   blank item has. A model saved without a Description field and an item
%   made without one must still load and insert.
%
%   Run tests:
%       runtests('nansen.unittest.config.VariableDescriptionTest')

    properties
        FilePath char
    end

    methods (TestClassSetup)
        function setupProject(testCase)
            % The model constructor resolves the current project.
            testCase.applyFixture(nansen.fixture.ProjectFixture)
        end
    end

    methods (TestMethodSetup)
        function createModelFile(testCase)
            import matlab.unittest.fixtures.TemporaryFolderFixture
            folder = testCase.applyFixture(TemporaryFolderFixture).Folder;
            testCase.FilePath = fullfile(folder, 'filepath_settings.json');
        end
    end

    methods (Test)
        function testBlankItemHasEmptyDescription(testCase)
            item = nansen.config.varmodel.VariableModel.getBlankItem();
            testCase.verifyEqual(item.Description, '')
        end

        function testItemWithoutDescriptionIsInserted(testCase)
            % Module templates are JSON files written without the field.
            % The model already has a variable, as a project does when a
            % module is added to it.
            model = nansen.config.varmodel.VariableModel(testCase.FilePath);
            existing = model.getDefaultItem('Existing');
            existing.Description = 'Membrane potential in mV';
            model.insertItem(existing);
            item = rmfield(model.getDefaultItem('Template'), 'Description');

            model.insertItem(item);

            testCase.verifyEqual(model.getItem('Template').Description, '')
            testCase.verifyEqual(model.getItem('Existing').Description, 'Membrane potential in mV')
        end

        function testItemIsInsertedIntoModelLoadedWithoutDescription(testCase)
            % A model object that was loaded before the field existed holds
            % items without it, and gets the new class definition when
            % the class file changes while NANSEN is open
            model = nansen.config.varmodel.VariableModel(testCase.FilePath);
            model.insertItem(model.getDefaultItem('Existing'));
            model.setData(rmfield(model.Data, 'Description'))

            model.insertItem(model.getDefaultItem('Second'));

            testCase.verifyEqual(model.getItem('Existing').Description, '')
            testCase.verifyEqual(model.getItem('Second').Description, '')
        end

        function testModelSavedWithoutDescriptionLoadsWithIt(testCase)
            model = nansen.config.varmodel.VariableModel(testCase.FilePath);
            item = model.getDefaultItem('Saved');
            item.Description = 'Membrane potential in mV';
            model.insertItem(item);
            model.save()

            S = jsondecode(fileread(testCase.FilePath));
            S.Data = rmfield(S.Data, 'Description');
            writelines(jsonencode(S), testCase.FilePath)

            reloaded = nansen.config.varmodel.VariableModel(testCase.FilePath);

            testCase.verifyEqual(reloaded.getItem('Saved').Description, '')
        end

        function testMatModelSavedWithoutDescriptionLoadsWithIt(testCase)
            % A model stored as a mat file is not conformed to the blank
            % item when it is read, as a json model is
            matFilePath = replace(testCase.FilePath, '.json', '.mat');
            model = nansen.config.varmodel.VariableModel(matFilePath);
            model.insertItem(model.getDefaultItem('Saved'));
            model.save()

            S = load(matFilePath);
            S.Data = rmfield(S.Data, 'Description');
            save(matFilePath, '-struct', 'S')

            reloaded = nansen.config.varmodel.VariableModel(matFilePath);

            testCase.verifyEqual(reloaded.getItem('Saved').Description, '')
        end
    end
end
