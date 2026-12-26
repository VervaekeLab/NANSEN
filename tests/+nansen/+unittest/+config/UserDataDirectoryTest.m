classdef UserDataDirectoryTest < matlab.unittest.TestCase
% UserDataDirectoryTest - Tests for where NANSEN keeps a user's data
%
%   Covers the UserDataDirectory preference, moving the directory, the
%   project catalog that is derived from it, and the machine specific
%   subfolder holding local project configurations.
%
%   Run tests:
%       runtests('nansen.unittest.config.UserDataDirectoryTest')

    properties
        UserSession nansen.internal.user.NansenUserSession
        ProjectManager nansen.config.project.ProjectManager

        % DefaultDirectory - User data directory before a test moves it
        DefaultDirectory char
    end

    properties (Constant)
        CATALOG_FILENAME = 'project_catalog.mat'
        LOCK_FILENAME = '.nansen_migration.lock'
    end

    methods (TestClassSetup)
        function setupProject(testCase)
            testCase.applyFixture(nansen.fixture.ProjectFixture)
        end
    end

    methods (TestMethodSetup)
        function getSession(testCase)
            testCase.UserSession = nansen.internal.user.NansenUserSession.instance();
            testCase.ProjectManager = nansen.ProjectManager();
            testCase.DefaultDirectory = testCase.UserSession.getCurrentUserDataDirectory();
        end
    end

    methods (Test)

        function testDefaultIsReleaseIndependent(testCase)
        % The default location must not sit inside the preference directory

            testCase.verifyTrue(testCase.UserSession.isUserDataDirectoryDefault())
            testCase.verifyTrue(startsWith(testCase.DefaultDirectory, userpath()))
            testCase.verifyFalse(startsWith(testCase.DefaultDirectory, prefdir()))
        end

        function testCatalogIsDerivedFromUserDataDirectory(testCase)
        % The catalog lives in a "projects" folder of the user data directory

            testCase.verifyEqual(testCase.ProjectManager.CatalogDirectory, ...
                char(fullfile(testCase.DefaultDirectory, 'projects')))
            testCase.verifyEqual(testCase.ProjectManager.CatalogPath, ...
                char(fullfile(testCase.DefaultDirectory, 'projects', testCase.CATALOG_FILENAME)))
        end

        function testSetUserDataDirectoryMovesTheCatalog(testCase)
        % The catalog follows the directory, and does not stay behind

            newDirectory = testCase.moveUserDataDirectory('relocated');

            testCase.verifyEqual(testCase.UserSession.getCurrentUserDataDirectory(), ...
                char(newDirectory))
            testCase.verifyTrue( ...
                isfile(fullfile(newDirectory, 'projects', testCase.CATALOG_FILENAME)))
            testCase.verifyFalse( ...
                isfile(fullfile(testCase.DefaultDirectory, 'projects', testCase.CATALOG_FILENAME)))

            % The project manager must follow, not keep the stale path
            testCase.verifyEqual(testCase.ProjectManager.CatalogDirectory, ...
                char(fullfile(newDirectory, 'projects')))
        end

        function testSetUserDataDirectoryIsRemembered(testCase)
        % A later session must resolve to the chosen directory

            newDirectory = testCase.moveUserDataDirectory('remembered');

            preferenceValue = nansen.internal.user.Preferences.readValue( ...
                nansen.prefdir, "UserDataDirectory");
            testCase.verifyEqual(preferenceValue, string(newDirectory))

            % This is the resolution a new user session performs on startup
            resolved = nansen.internal.user.NansenUserSession.getUserDataDirectory( ...
                testCase.UserSession.CurrentUserName);
            testCase.verifyEqual(resolved, char(newDirectory))
        end

        function testEmptyValueRestoresTheDefault(testCase)
        % An empty value moves everything back under the userpath

            testCase.moveUserDataDirectory('temporary');
            testCase.UserSession.setUserDataDirectory("")

            testCase.verifyEqual(testCase.UserSession.getCurrentUserDataDirectory(), ...
                testCase.DefaultDirectory)
            testCase.verifyTrue(testCase.UserSession.isUserDataDirectoryDefault())

            % The default is stored as unset, so it keeps following userpath
            preferenceValue = nansen.internal.user.Preferences.readValue( ...
                nansen.prefdir, "UserDataDirectory");
            testCase.verifyEqual(preferenceValue, "")

            % Other releases must not be sent to the old location
            testCase.verifyFalse(isfile( ...
                nansen.internal.user.UserDataRedirect.getFilePath(testCase.DefaultDirectory)))
        end

        function testRedirectPointsOtherReleasesToTheDirectory(testCase)
        % A release without its own preference follows the redirect file

            import nansen.internal.user.NansenUserSession
            import nansen.internal.user.UserDataRedirect

            newDirectory = testCase.moveUserDataDirectory('redirected');

            testCase.verifyEqual(UserDataRedirect.read(testCase.DefaultDirectory), ...
                string(newDirectory))

            % Clear the preference on file, as in a release that never set it
            preferences = testCase.UserSession.Preferences;
            preferences.UserDataDirectory = "";
            testCase.addTeardown(@() testCase.restorePreference(newDirectory))

            resolved = NansenUserSession.getUserDataDirectory( ...
                testCase.UserSession.CurrentUserName);
            testCase.verifyEqual(resolved, char(newDirectory))
        end

        function testCurrentProjectIsPreservedAcrossMove(testCase)
        % Moving must not deselect the current project

            projectName = testCase.ProjectManager.CurrentProject;
            testCase.assumeNotEmpty(projectName)

            testCase.moveUserDataDirectory('withcurrentproject');

            testCase.verifyEqual(testCase.ProjectManager.CurrentProject, projectName)
        end

        function testOnlyProjectsInMovedFoldersAreRepointed(testCase)
        % A project folder beside the user data folders stays where it is,
        % so its catalog entry must keep naming that place

            projectManager = testCase.ProjectManager;

            movedName = "project_in_catalog_folder";
            keptName = "project_beside_data_folders";
            movedPath = fullfile(testCase.DefaultDirectory, 'projects', movedName);
            keptPath = fullfile(testCase.DefaultDirectory, keptName);

            projectManager.addProject(movedName, "", movedPath)
            testCase.addTeardown(@() projectManager.removeProject(movedName))
            projectManager.addProject(keptName, "", keptPath)
            testCase.addTeardown(@() projectManager.removeProject(keptName))

            newDirectory = testCase.moveUserDataDirectory('repointed');

            movedProject = projectManager.getProject(movedName);
            keptProject = projectManager.getProject(keptName);

            testCase.verifyEqual(movedProject.Path, ...
                char(fullfile(newDirectory, 'projects', movedName)))
            testCase.verifyEqual(keptProject.Path, char(keptPath))
        end

        function testMissingPreferredDirectoryIsReported(testCase)
        % A drive that is not connected must not look like an empty profile

            import nansen.internal.user.NansenUserSession

            userName = testCase.UserSession.CurrentUserName;
            missingDirectory = testCase.createTemporaryDirectory('unavailable');

            testCase.addTeardown(@() testCase.restartOnDefaultDirectory(userName))

            preferences = testCase.UserSession.Preferences;
            preferences.UserDataDirectory = string(missingDirectory);
            NansenUserSession.instance(userName, "reset");

            testCase.verifyWarning( ...
                @() NansenUserSession.instance(userName, "force", true, ConfirmNewUser=false), ...
                'NANSEN:UserSession:UserDataDirectoryUnavailable')
            testCase.verifyFalse(isfolder(missingDirectory))
        end

        function testRemovedEmptyFolderIsNotReportedAsMoved(testCase)
        % An empty folder left in the preference directory is removed, and
        % nothing was moved out of that directory then

            import nansen.internal.user.NansenUserSession

            userName = testCase.UserSession.CurrentUserName;
            legacyFolder = fullfile(NansenUserSession.getPrefdir(userName), 'settings');

            utility.filewrite(fullfile(nansen.localpath('user_settings'), 'marker.txt'), 'marker')
            mkdir(legacyFolder)

            NansenUserSession.instance(userName, "reset");
            output = evalc('NansenUserSession.instance(userName, "force", true, ConfirmNewUser=false);');

            testCase.verifyFalse(isfolder(legacyFolder))
            testCase.verifyFalse(contains(output, "moved out of MATLAB's preference directory"))
        end

        function testRefusesDirectoryHoldingACatalog(testCase)
        % An existing catalog must never be overwritten by the move

            newDirectory = testCase.createTemporaryDirectory('occupied');
            mkdir(fullfile(newDirectory, 'projects'))

            projectCatalog = nansen.config.project.ProjectManager.getEmptyProjectStruct();
            save(fullfile(newDirectory, 'projects', testCase.CATALOG_FILENAME), 'projectCatalog')

            testCase.verifyError( ...
                @() testCase.UserSession.setUserDataDirectory(newDirectory), ...
                'NANSEN:UserSession:UserDataDirectoryInUse')

            % The refused move must leave everything where it was
            testCase.verifyEqual(testCase.UserSession.getCurrentUserDataDirectory(), ...
                testCase.DefaultDirectory)
            testCase.verifyTrue( ...
                isfile(fullfile(testCase.DefaultDirectory, 'projects', testCase.CATALOG_FILENAME)))
        end

        function testRefusesDirectoryWithUserDataFolder(testCase)
        % A folder of the user's own, such as a Dropbox root, can hold a
        % settings folder. Merging into it would mix the two.

            newDirectory = testCase.createTemporaryDirectory('withsettings');
            mkdir(fullfile(newDirectory, 'settings'))

            testCase.verifyError( ...
                @() testCase.UserSession.setUserDataDirectory(newDirectory), ...
                'NANSEN:UserSession:UserDataDirectoryInUse')

            testCase.verifyEqual(testCase.UserSession.getCurrentUserDataDirectory(), ...
                testCase.DefaultDirectory)
            testCase.verifyEmpty(dir(fullfile(newDirectory, 'settings', '*.mat')))
        end

        function testRefusesDirectoryInsideCurrent(testCase)
        % Choosing <current>/local would move local into local/local

            newDirectory = fullfile(testCase.DefaultDirectory, 'local');

            testCase.verifyError( ...
                @() testCase.UserSession.setUserDataDirectory(newDirectory), ...
                'NANSEN:UserSession:NestedUserDataDirectory')

            testCase.verifyTrue( ...
                isfile(fullfile(testCase.DefaultDirectory, 'projects', testCase.CATALOG_FILENAME)))
        end

        function testRejectsRelativePath(testCase)
        % A relative path would resolve against the current folder

            testCase.verifyError( ...
                @() testCase.UserSession.setUserDataDirectory("relative/nansen"), ...
                'NANSEN:UserSession:RelativeUserDataDirectory')
        end

        function testRejectsMissingParent(testCase)
        % Only the directory itself is created, not a chain of parents

            temporaryDirectory = testCase.createTemporaryDirectory('missingparent');
            newDirectory = fullfile(temporaryDirectory, 'nansen');

            testCase.verifyError( ...
                @() testCase.UserSession.setUserDataDirectory(newDirectory), ...
                'NANSEN:UserSession:MissingParentDirectory')
        end

        function testLocalDirectoryIsKeyedByMachine(testCase)
        % Machines sharing a user data directory must not share this folder

            machineIdentifier = nansen.internal.system.getMachineIdentifier();

            testCase.verifyEqual(nansen.localdatadir(), ...
                char(fullfile(testCase.DefaultDirectory, 'local', machineIdentifier)))

            % Project configurations sit under the machine folder
            testCase.verifyEqual(testCase.ProjectManager.getLocalDirectory(), ...
                char(fullfile(nansen.localdatadir(), 'projects')))
        end

        function testSharedConfigurationsResolveUnderUserData(testCase)
        % Settings and options belong to the user, not to a machine

            testCase.verifyEqual(nansen.localpath('user_settings'), ...
                char(fullfile(testCase.DefaultDirectory, 'settings')))
            testCase.verifyEqual(nansen.localpath('custom_options'), ...
                char(fullfile(testCase.DefaultDirectory, 'custom_options')))
        end

        function testMachineStateResolvesUnderLocalDirectory(testCase)
        % Queued tasks and watched folders name state of one machine

            testCase.verifyEqual(nansen.localpath('TaskList'), ...
                char(fullfile(nansen.localdatadir(), 'task_list.mat')))
            testCase.verifyEqual(nansen.localpath('WatchFolderCatalog'), ...
                char(fullfile(nansen.localdatadir(), 'watch_folder_catalog.mat')))
        end

        function testSharedConfigurationsMoveWithTheDirectory(testCase)
        % Settings and options follow the user data directory

            settingsMarker = fullfile(nansen.localpath('user_settings'), 'marker.txt');
            optionsMarker = fullfile(nansen.localpath('custom_options'), 'marker.txt');
            utility.filewrite(settingsMarker, 'marker')
            utility.filewrite(optionsMarker, 'marker')

            newDirectory = testCase.moveUserDataDirectory('withsharedconfigs');

            testCase.verifyTrue(isfile(fullfile(newDirectory, 'settings', 'marker.txt')))
            testCase.verifyTrue(isfile(fullfile(newDirectory, 'custom_options', 'marker.txt')))
            testCase.verifyFalse(isfile(settingsMarker))
            testCase.verifyFalse(isfile(optionsMarker))
        end

        function testLocalProjectPathIsUnderLocalDirectory(testCase)
        % Local project configurations live in the machine specific folder

            projectName = testCase.ProjectManager.CurrentProject;
            testCase.assumeNotEmpty(projectName)

            localProjectPath = nansen.config.project.ProjectManager.getProjectPath( ...
                projectName, 'local');

            expectedPath = char( fullfile( ...
                testCase.ProjectManager.getLocalDirectory(), projectName) );

            testCase.verifyEqual(char(localProjectPath), expectedPath)
            testCase.verifyTrue(isfolder(localProjectPath))
        end

        function testLocalConfigurationsMoveWithTheDirectory(testCase)
        % Machine specific configurations follow the user data directory

            projectName = testCase.ProjectManager.CurrentProject;
            testCase.assumeNotEmpty(projectName)

            localProjectPath = nansen.config.project.ProjectManager.getProjectPath( ...
                projectName, 'local');
            markerFilePath = fullfile(localProjectPath, 'marker.txt');
            utility.filewrite(markerFilePath, 'marker')

            testCase.moveUserDataDirectory('withlocalconfigs');

            movedMarkerFilePath = fullfile( ...
                testCase.ProjectManager.getLocalDirectory(), projectName, 'marker.txt');

            testCase.verifyTrue(isfile(movedMarkerFilePath))
            testCase.verifyFalse(isfile(markerFilePath))
        end

        function testStartingASessionStoresTheLayoutVersion(testCase)
        % The next migration reads this number to know where to start

            import nansen.internal.user.NansenUserSession
            import nansen.internal.user.UserDataLayout

            UserDataLayout.remove(testCase.DefaultDirectory)

            userName = testCase.UserSession.CurrentUserName;
            NansenUserSession.instance(userName, "reset");
            NansenUserSession.instance(userName, "force", true, ConfirmNewUser=false);

            testCase.verifyEqual(UserDataLayout.read(testCase.DefaultDirectory), ...
                UserDataLayout.CURRENT_VERSION)
        end

        function testNewProfileGetsTheCurrentLayoutVersion(testCase)
        % A directory that a session creates is in the current layout.
        % Without a version, the next start would run every migration
        % step on it.

            import nansen.internal.user.NansenUserSession
            import nansen.internal.user.UserDataLayout

            testUserName = testCase.UserSession.CurrentUserName;
            newUserName = "test_" + string(nansen.util.getuuid());
            userDataDirectory = NansenUserSession.getDefaultUserDataDirectory(newUserName);

            % Teardown runs in reverse order: remove the new profile, then
            % start the session of the test profile for the tests that follow
            testCase.addTeardown( ...
                @() NansenUserSession.instance(testUserName, "force", true, ConfirmNewUser=false))
            testCase.addTeardown(@() testCase.deleteProfile(newUserName))

            NansenUserSession.instance(testUserName, "reset");
            testCase.assertFalse(isfolder(userDataDirectory))

            NansenUserSession.instance(newUserName, "force", true, ConfirmNewUser=false);

            testCase.verifyEqual(UserDataLayout.read(userDataDirectory), ...
                UserDataLayout.CURRENT_VERSION)
        end

        function testMigrationLockIsReleasedWhenTheSessionHasStarted(testCase)
        % A lock left behind would make every other MATLAB wait

            import nansen.internal.user.NansenUserSession
            import nansen.internal.user.UserDataLayout

            % A directory without a version makes the session take the lock
            UserDataLayout.remove(testCase.DefaultDirectory)

            testCase.restartSession()

            testCase.verifyEqual(UserDataLayout.read(testCase.DefaultDirectory), ...
                UserDataLayout.CURRENT_VERSION)
            testCase.verifyFalse(isfile(fullfile(testCase.DefaultDirectory, testCase.LOCK_FILENAME)))
        end

        function testSessionWithNothingToMigrateDoesNotWaitForTheLock(testCase)
        % The lock belongs to another MATLAB, so this session must neither
        % wait for it nor remove it

            lockPath = testCase.createLockFile(testCase.DefaultDirectory);

            testCase.restartSession()

            testCase.verifyTrue(isfile(lockPath))
        end

        function testPreferenceDirectoryAsUserDataDoesNotWaitForTheLock(testCase)
        % The user data folders are then in the preference directory to
        % stay, so there is nothing to migrate

            import nansen.internal.user.NansenUserSession

            userName = testCase.UserSession.CurrentUserName;
            preferenceDirectory = NansenUserSession.getPrefdir(userName);

            testCase.UserSession.setUserDataDirectory(preferenceDirectory)
            testCase.addTeardown(@() setUserDataDirectory(NansenUserSession.instance(), ""))

            lockPath = testCase.createLockFile(preferenceDirectory);

            testCase.restartSession()

            testCase.verifyTrue(isfile(lockPath))
        end

        function testLayoutIsCheckedAgainAfterWaitingForTheLock(testCase)
        % Another MATLAB can take the directory to a later layout while
        % this session waits for the lock

            import nansen.internal.user.NansenUserSession
            import nansen.internal.user.UserDataLayout

            userName = testCase.UserSession.CurrentUserName;
            directory = testCase.DefaultDirectory;

            % Teardown runs in reverse order. Later tests need the session
            % of the test profile, or instance() would open the real one.
            testCase.addTeardown( ...
                @() NansenUserSession.instance(userName, "force", true, ConfirmNewUser=false))
            testCase.addTeardown(@() UserDataLayout.write(directory))

            % A directory without a version makes the session take the lock
            UserDataLayout.remove(directory)
            lockPath = testCase.createLockFile(directory);
            NansenUserSession.instance(userName, "reset");

            % Stands in for another MATLAB finishing its migration
            finishLater = timer('StartDelay', 0.5, 'TimerFcn', ...
                @(~, ~) finishMigrationToLaterLayout(directory, lockPath));
            testCase.addTeardown(@() delete(finishLater))
            start(finishLater)

            testCase.verifyError( ...
                @() NansenUserSession.instance(userName, "force", true, ConfirmNewUser=false), ...
                'NANSEN:UserSession:UserDataLayoutNewer')
            testCase.verifyFalse(isfile(lockPath))
        end

        function testLayoutVersionFollowsTheData(testCase)
        % The directory that no longer holds the data must not claim to be set up

            import nansen.internal.user.UserDataLayout

            newDirectory = testCase.moveUserDataDirectory('versioned');

            testCase.verifyEqual(UserDataLayout.read(newDirectory), UserDataLayout.CURRENT_VERSION)
            testCase.verifyFalse(isfile(UserDataLayout.getFilePath(testCase.DefaultDirectory)))
        end

        function testSessionOnCurrentCodeDoesNotAskForARestart(testCase)
            testCase.verifyWarningFree(@() testCase.UserSession.getCurrentUserDataDirectory())
        end

        function testRestartIsNotNeededInANormalSession(testCase)
            testCase.verifyFalse(testCase.UserSession.isRestartNeeded())
        end

        function testDataFromALaterLayoutNeedsARestart(testCase)
        % Another MATLAB took the directory to a later layout

            import nansen.internal.user.UserDataLayout

            testCase.addTeardown(@() UserDataLayout.write(testCase.DefaultDirectory))
            UserDataLayout.write(testCase.DefaultDirectory, UserDataLayout.CURRENT_VERSION + 1)

            testCase.verifyTrue(testCase.UserSession.isRestartNeeded())
        end

        function testNewerLayoutStopsTheSession(testCase)
        % Checking out older code must not let it write to newer data

            import nansen.internal.user.NansenUserSession
            import nansen.internal.user.UserDataLayout

            userName = testCase.UserSession.CurrentUserName;

            % Teardown runs in reverse order. Later tests need the session
            % of the test profile, or instance() would open the real one.
            testCase.addTeardown( ...
                @() NansenUserSession.instance(userName, "force", true, ConfirmNewUser=false))
            testCase.addTeardown(@() UserDataLayout.write(testCase.DefaultDirectory))

            UserDataLayout.write(testCase.DefaultDirectory, UserDataLayout.CURRENT_VERSION + 1)
            NansenUserSession.instance(userName, "reset");

            testCase.verifyError( ...
                @() NansenUserSession.instance(userName, "force", true, ConfirmNewUser=false), ...
                'NANSEN:UserSession:UserDataLayoutNewer')
        end
    end

    methods (Access = private)

        function newDirectory = moveUserDataDirectory(testCase, folderName)
        %moveUserDataDirectory Move the directory, and move it back afterwards

            newDirectory = testCase.createTemporaryDirectory(folderName);
            testCase.UserSession.setUserDataDirectory(newDirectory)

            % Added after the temporary folder fixture, so that teardown
            % moves the data back before the folder is removed.
            testCase.addTeardown( ...
                @() testCase.UserSession.setUserDataDirectory("") )
        end

        function restartOnDefaultDirectory(~, userName)
        %restartOnDefaultDirectory Clear the preference, and start the session again
        %
        %   The tests that follow need a session of the test profile whose
        %   project manager reads the default directory.

            import nansen.internal.user.NansenUserSession

            warningState = warning('off', 'NANSEN:UserSession:UserDataDirectoryUnavailable');
            restoreWarning = onCleanup(@() warning(warningState));

            userSession = NansenUserSession.instance(userName, "force", true, ConfirmNewUser=false);
            preferences = userSession.Preferences;
            preferences.UserDataDirectory = "";

            NansenUserSession.instance(userName, "reset");
            NansenUserSession.instance(userName, "force", true, ConfirmNewUser=false);
        end

        function deleteProfile(~, userName)
        %deleteProfile End the session of a profile, and remove its two directories

            import nansen.internal.user.NansenUserSession

            preferenceDirectory = NansenUserSession.getPrefdir(userName);
            userDataDirectory = NansenUserSession.getDefaultUserDataDirectory(userName);

            NansenUserSession.instance(userName, "reset");

            if isfolder(userDataDirectory); rmdir(userDataDirectory, "s"); end
            if isfolder(preferenceDirectory); rmdir(preferenceDirectory, "s"); end
        end

        function restartSession(testCase)
        %restartSession End the session of the test profile, and start it again

            import nansen.internal.user.NansenUserSession

            userName = testCase.UserSession.CurrentUserName;

            NansenUserSession.instance(userName, "reset");
            NansenUserSession.instance(userName, "force", true, ConfirmNewUser=false);
        end

        function lockPath = createLockFile(testCase, directory)
        %createLockFile Create the migration lock file, as another MATLAB would

            lockPath = fullfile(directory, testCase.LOCK_FILENAME);

            fclose(fopen(lockPath, 'w'));
            testCase.addTeardown(@() deleteFileIfPresent(lockPath))
        end

        function restorePreference(testCase, userDataDirectory)
        %restorePreference Set the preference back to the directory in use

            preferences = testCase.UserSession.Preferences;
            preferences.UserDataDirectory = string(userDataDirectory);
        end

        function folderPath = createTemporaryDirectory(testCase, folderName)
        %createTemporaryDirectory Get a path within a temporary folder
        %
        %   The folder itself is not created, so that callers can use it to
        %   test both an existing and a missing directory.

            import matlab.unittest.fixtures.TemporaryFolderFixture

            temporaryFolder = testCase.applyFixture(TemporaryFolderFixture);
            folderPath = fullfile(temporaryFolder.Folder, folderName);
        end
    end
end

function finishMigrationToLaterLayout(directory, lockPath)
%finishMigrationToLaterLayout Store a later layout version, and release the lock

    import nansen.internal.user.UserDataLayout

    UserDataLayout.write(directory, UserDataLayout.CURRENT_VERSION + 1)
    delete(lockPath)
end

function deleteFileIfPresent(filePath)
%deleteFileIfPresent Delete a file that a test can have removed already

    if isfile(filePath)
        delete(filePath)
    end
end
