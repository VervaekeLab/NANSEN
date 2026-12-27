classdef ProjectModuleChangeTest < matlab.unittest.TestCase
    %ProjectModuleChangeTest Changing the optional modules of a project
    %
    %   setOptionalModules saves the module names in the project preferences
    %   and calls updateModules, which adds new modules to IncludedModules
    %   and to the project's file adapter registry, and removes deselected
    %   modules from both. The App calls setOptionalModules when modules are
    %   selected in the Module Manager.
    %
    %   The tests run inside a temporary project, which includes only the
    %   core module. The two modules they add are created in a temporary
    %   folder. Their file adapters are defined by fileadapter.json files.
    %   Both modules have an adapter named RegistryTestAdapter, and the
    %   first module has an adapter with the name of a core module adapter.
    %   A third module has a data variable that the variable model rejects.
    %
    %   Run tests:
    %       runtests('nansen.unittest.config.project.ProjectModuleChangeTest')

    properties (Constant)
        ModuleName = 'nansentest.registrymodule'
        SecondModuleName = 'nansentest.secondmodule'
        RejectedVariableModuleName = 'nansentest.rejectedvariablemodule'
        RejectedVariableModuleAdapterName = "RejectedVariableModuleAdapter"
        AdapterName = "RegistryTestAdapter"
        CoreAdapterName = "MatFile"
    end

    properties
        Project
    end

    methods (TestClassSetup)
        function useTemporaryProject(testCase)
        %useTemporaryProject Create a project and the modules it can include
            import matlab.unittest.fixtures.PathFixture
            import matlab.unittest.fixtures.TemporaryFolderFixture

            testCase.applyFixture(nansen.fixture.ProjectFixture())
            testCase.Project = nansen.getCurrentProject();

            folderFixture = testCase.applyFixture(TemporaryFolderFixture);
            testCase.createModule(folderFixture.Folder, testCase.ModuleName, ...
                [testCase.AdapterName, testCase.CoreAdapterName])
            testCase.createModule(folderFixture.Folder, testCase.SecondModuleName, ...
                testCase.AdapterName)
            moduleFolder = testCase.createModule(folderFixture.Folder, ...
                testCase.RejectedVariableModuleName, testCase.RejectedVariableModuleAdapterName);
            testCase.createDataVariable(moduleFolder, "not a valid name")

            % Module.fromName finds a module outside the NANSEN module
            % folder through its package folder on the MATLAB path.
            testCase.applyFixture(PathFixture(folderFixture.Folder))
        end
    end

    methods (TestMethodSetup)
        function restoreCoreModuleOnly(testCase)
        %restoreCoreModuleOnly Leave the project with the core module only
            testCase.addTeardown(@() testCase.Project.setOptionalModules({}))
        end
    end

    methods (Test)

        function testAddingModuleIncludesIt(testCase)
        %testAddingModuleIncludesIt A selected module is added to IncludedModules
            testCase.Project.setOptionalModules({testCase.ModuleName})

            includedModules = testCase.Project.IncludedModules;
            moduleIds = [includedModules.ID];
            testCase.verifyTrue(ismember(testCase.ModuleName, moduleIds))
        end

        function testAddedModuleFileAdapterIsListed(testCase)
        %testAddedModuleFileAdapterIsListed The registry lists the adapters of an added module
            testCase.Project.setOptionalModules({testCase.ModuleName})

            entries = testCase.Project.FileAdapterRegistry.list();
            testCase.verifyTrue(any([entries.FileAdapterName] == testCase.AdapterName))
        end

        function testRemovingModuleRemovesItsFileAdapters(testCase)
        %testRemovingModuleRemovesItsFileAdapters A deselected module and its adapters are removed
            testCase.Project.setOptionalModules({testCase.ModuleName})
            testCase.Project.setOptionalModules({})

            includedModules = testCase.Project.IncludedModules;
            moduleIds = [includedModules.ID];
            testCase.verifyFalse(ismember(testCase.ModuleName, moduleIds))

            entries = testCase.Project.FileAdapterRegistry.list();
            testCase.verifyFalse(any([entries.FileAdapterName] == testCase.AdapterName))
        end

        function testRemovingTwoModulesKeepsCoreModule(testCase)
        %testRemovingTwoModulesKeepsCoreModule Two modules deselected in one step are both removed
        %
        %   A new module goes first in IncludedModules, so the two modules
        %   are not in alphabetical order there.
            coreModuleName = string(nansen.common.constant.BaseModuleName);
            testCase.Project.setOptionalModules({testCase.ModuleName, testCase.SecondModuleName})
            testCase.Project.setOptionalModules({})

            includedModules = testCase.Project.IncludedModules;
            testCase.verifyEqual(string([includedModules.ID]), coreModuleName)

            % A later selection adds its module to the registry again.
            testCase.Project.setOptionalModules({testCase.ModuleName})
            includedModules = testCase.Project.IncludedModules;
            testCase.verifyEqual(string([includedModules.ID]), ...
                [string(testCase.ModuleName), coreModuleName])
            testCase.verifyNotEmpty(testCase.Project.FileAdapterRegistry.get(testCase.AdapterName))
        end

        function testModuleWithRejectedVariableIsInRegistry(testCase)
        %testModuleWithRejectedVariableIsInRegistry A module that stays included is in the registry
        %
        %   The variable model raises an error for the data variable of the
        %   module, after the module was added to IncludedModules.
            testCase.verifyError( ...
                @() testCase.Project.setOptionalModules({testCase.RejectedVariableModuleName}), ...
                'NANSEN:VariableModel:InvalidVariableName')

            includedModules = testCase.Project.IncludedModules;
            testCase.assertTrue(ismember(testCase.RejectedVariableModuleName, [includedModules.ID]))

            registry = testCase.Project.FileAdapterRegistry;
            testCase.verifyNotEmpty(registry.get(testCase.RejectedVariableModuleAdapterName))
        end

        function testModuleAdapterReplacesCoreAdapter(testCase)
        %testModuleAdapterReplacesCoreAdapter A module has priority over the core module
            registry = testCase.Project.FileAdapterRegistry;
            coreEntry = registry.get(testCase.CoreAdapterName);
            testCase.assertNotEmpty(coreEntry)

            testCase.Project.setOptionalModules({testCase.ModuleName})

            entry = registry.get(testCase.CoreAdapterName);
            testCase.verifyTrue(startsWith(entry.FunctionName, testCase.ModuleName + "."))
            testCase.verifyNotEqual(entry.FunctionName, coreEntry.FunctionName)
        end

        function testLastAddedModuleReplacesEarlierModuleAdapter(testCase)
        %testLastAddedModuleReplacesEarlierModuleAdapter A new module goes before the other modules
            testCase.Project.setOptionalModules({testCase.ModuleName, testCase.SecondModuleName})

            entry = testCase.Project.FileAdapterRegistry.get(testCase.AdapterName);
            testCase.verifyTrue(startsWith(entry.FunctionName, testCase.SecondModuleName + "."))
        end

        function testProjectAdapterReplacesModuleAdapter(testCase)
        %testProjectAdapterReplacesModuleAdapter The project's own folder has the highest priority
            registry = testCase.Project.FileAdapterRegistry;
            projectAdapterFolder = testCase.createFileAdapter( ...
                testCase.Project.getFileAdapterFolder(), testCase.AdapterName);
            testCase.addTeardown(@() registry.markStale())
            testCase.addTeardown(@() rmdir(projectAdapterFolder, 's'))

            testCase.Project.setOptionalModules({testCase.ModuleName})

            entry = registry.get(testCase.AdapterName);
            testCase.verifyTrue(startsWith(entry.FunctionName, string(testCase.Project.Name) + "."))
        end
    end

    methods (Access = private)

        function moduleFolder = createModule(testCase, rootFolder, moduleName, adapterNames)
        %createModule Write a module with sidecar file adapters to rootFolder
            packagePath = "+" + replace(moduleName, ".", filesep + "+");
            moduleFolder = fullfile(rootFolder, packagePath);
            mkdir(moduleFolder)

            moduleSpecification = sprintf([ ...
                '{\n', ...
                '    "_type": "NANSEN Module Specification",\n', ...
                '    "_version": "1.0.0",\n', ...
                '    "Properties": {\n', ...
                '        "Name": "Registry Test Module",\n', ...
                '        "Description": "Module with file adapters"\n', ...
                '    }\n', ...
                '}']);
            utility.filewrite(char(fullfile(moduleFolder, 'module.nansen.json')), ...
                moduleSpecification)

            for adapterName = adapterNames
                testCase.createFileAdapter(fullfile(moduleFolder, '+fileadapter'), adapterName);
            end
        end

        function createDataVariable(~, moduleFolder, variableName)
        %createDataVariable Write a data variable specification to a module folder
            variableFolder = fullfile(moduleFolder, 'resources', 'datavariables');
            mkdir(variableFolder)

            variableSpecification = sprintf([ ...
                '{\n', ...
                '    "_type": "Nansen File Variable Specification",\n', ...
                '    "_version": "1.0.0",\n', ...
                '    "Properties": {\n', ...
                '        "VariableName": "%s",\n', ...
                '        "DataLocation": "TestDataLocation",\n', ...
                '        "DataLocationUuid": "",\n', ...
                '        "Subfolder": "",\n', ...
                '        "FileNameExpression": "",\n', ...
                '        "FileType": ".mat",\n', ...
                '        "FileAdapter": "Default",\n', ...
                '        "DataType": "",\n', ...
                '        "Alias": "",\n', ...
                '        "GroupName": "",\n', ...
                '        "IsCustom": false,\n', ...
                '        "IsInternal": false,\n', ...
                '        "IsFavorite": false,\n', ...
                '        "PathInFile": ""\n', ...
                '    }\n', ...
                '}'], variableName);
            utility.filewrite(char(fullfile(variableFolder, 'TestVariable.json')), ...
                variableSpecification)
        end

        function adapterFolder = createFileAdapter(~, fileAdapterRootFolder, adapterName)
        %createFileAdapter Write a sidecar file adapter to a +fileadapter folder
            adapterFolder = fullfile(fileAdapterRootFolder, "+" + adapterName);
            mkdir(adapterFolder)

            adapterSpecification = sprintf([ ...
                '{\n', ...
                '    "_type": "FileAdapter",\n', ...
                '    "_version": "1.0.0",\n', ...
                '    "Properties": {\n', ...
                '        "Name": "%s",\n', ...
                '        "Description": "",\n', ...
                '        "SupportedFileTypes": [".rtst"],\n', ...
                '        "FileExpression": "",\n', ...
                '        "DataType": "generic",\n', ...
                '        "IsGeneral": false,\n', ...
                '        "ReadFunction": "",\n', ...
                '        "WriteFunction": "",\n', ...
                '        "ViewFunction": ""\n', ...
                '    }\n', ...
                '}'], adapterName);
            utility.filewrite(char(fullfile(adapterFolder, 'fileadapter.json')), ...
                adapterSpecification)
        end
    end
end
