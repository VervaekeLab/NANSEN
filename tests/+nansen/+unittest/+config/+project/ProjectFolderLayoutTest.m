classdef ProjectFolderLayoutTest < matlab.unittest.TestCase
%ProjectFolderLayoutTest Tests that path helpers follow the layout that Project defines
%
%   The folder names of a project are defined by constants of
%   nansen.config.project.Project. A helper that spells a name out again
%   can drift away from them.
%
%   Run tests:
%       runtests('nansen.unittest.config.project.ProjectFolderLayoutTest')

    properties (TestParameter)
        ConfigurationKeyword = {'FilePathSettings', 'DataLocationSettings', ...
            'DataLocationCatalog', 'PipelineAssignmentModel'}
    end

    properties
        ProjectFolder (1,1) string
    end

    methods (TestMethodSetup)
        function createProjectFolder(testCase)
            import matlab.unittest.fixtures.TemporaryFolderFixture

            fixture = testCase.applyFixture(TemporaryFolderFixture);
            testCase.ProjectFolder = fixture.Folder;
        end
    end

    methods (Test)

        function testMetaTableFolderFollowsTheLayout(testCase)
            import nansen.config.project.Project

            folderPath = nansen.config.project.ProjectManager.getProjectSubPath( ...
                'MetaTable', char(testCase.ProjectFolder));

            testCase.verifyEqual(string(folderPath), ...
                fullfile(testCase.ProjectFolder, Project.METATABLE_FOLDER_NAME))
        end

        function testMetaTableCatalogPathFollowsTheLayout(testCase)
            import nansen.config.project.Project

            filePath = nansen.config.project.ProjectManager.getProjectSubPath( ...
                'MetaTableCatalog', char(testCase.ProjectFolder));

            testCase.verifyEqual(string(fileparts(filePath)), ...
                fullfile(testCase.ProjectFolder, Project.METATABLE_FOLDER_NAME))
        end

        function testConfigurationPathsFollowTheLayout(testCase, ConfigurationKeyword)
            import nansen.config.project.Project

            pathStr = nansen.config.project.ProjectManager.getProjectSubPath( ...
                ConfigurationKeyword, char(testCase.ProjectFolder));

            testCase.verifyEqual(string(fileparts(pathStr)), ...
                fullfile(testCase.ProjectFolder, Project.CONFIG_FOLDER_NAME))
        end

        function testMetaTableCatalogFollowsTheLayout(testCase)
            import nansen.config.project.Project

            testCase.applyFixture(nansen.fixture.ProjectFixture)

            currentProjectFolder = nansen.ProjectManager().CurrentProjectPath;
            catalogPath = nansen.metadata.MetaTableCatalog.getFilePath();

            testCase.verifyEqual(string(fileparts(catalogPath)), ...
                string(fullfile(currentProjectFolder, Project.METATABLE_FOLDER_NAME)))
        end

        function testCatalogPathUsesTheConfigurationFolder(testCase)
        % The comparison is exact, because Configurations and configurations
        % are different folders on a case sensitive file system

            testCase.applyFixture(nansen.fixture.ProjectFixture)

            project = nansen.getCurrentProject();
            catalogPath = nansen.config.project.ProjectManager.getProjectCatalogPath('SomeCatalog');

            testCase.verifyEqual(string(fileparts(catalogPath)), ...
                string(project.getConfigurationFolder()))
        end

        function testOpeningAProjectBringsItUpToDate(testCase)
            import nansen.config.project.ProjectFolderLayout

            testCase.applyFixture(nansen.fixture.ProjectFixture)

            projectManager = nansen.ProjectManager();
            projectName = projectManager.CurrentProject;
            projectFolder = projectManager.CurrentProjectPath;

            ProjectFolderLayout.write(projectFolder, ProjectFolderLayout.FIRST_VERSION)
            projectManager.reset()

            projectManager.getProjectObject(projectName);

            testCase.verifyEqual(ProjectFolderLayout.read(projectFolder), ...
                ProjectFolderLayout.CURRENT_VERSION)
        end

        function testProjectFromNewerCodeCanNotBeOpened(testCase)
            import nansen.config.project.ProjectFolderLayout

            testCase.applyFixture(nansen.fixture.ProjectFixture)

            projectManager = nansen.ProjectManager();
            projectName = projectManager.CurrentProject;
            projectFolder = projectManager.CurrentProjectPath;

            % Runs before the fixture removes the project
            testCase.addTeardown(@() ProjectFolderLayout.write(projectFolder))

            ProjectFolderLayout.write(projectFolder, ProjectFolderLayout.CURRENT_VERSION + 1)
            projectManager.reset()

            testCase.verifyError(@() projectManager.getProjectObject(projectName), ...
                'NANSEN:Project:LayoutNewer')
        end
    end
end
