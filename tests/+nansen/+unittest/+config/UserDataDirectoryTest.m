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
        % UserName - Name of the throwaway profile that the tests run on
        UserName (1,1) string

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
            fixture = testCase.applyFixture(nansen.fixture.ProjectFixture);
            testCase.UserName = fixture.UserSession.CurrentUserName;

            testCase.fatalAssertTrue(startsWith(testCase.UserName, "test_"), ...
                "The tests move user data, and must run on a throwaway profile.")
        end
    end

    methods (TestMethodSetup)
        function getSession(testCase)
        % A test that ends the session, or whose session fails to start,
        % leaves no session active. The session is therefore started by
        % name here, and the test stops if that does not give the session
        % of the throwaway profile.

            testCase.UserSession = testCase.startSession();
            testCase.fatalAssertEqual(string(testCase.UserSession.CurrentUserName), testCase.UserName)

            testCase.ProjectManager = testCase.UserSession.getProjectManager();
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

            missingDirectory = testCase.createTemporaryDirectory('unavailable');

            % Teardown runs in reverse order: the settings file is removed
            % before the session starts on the default directory again
            testCase.addTeardown(@() testCase.restartOnDefaultDirectory())
            legacyFilePath = testCase.createLegacySettingsFile();

            userSession = testCase.restartWithPreference(missingDirectory);

            % Nothing is moved out of the preference directory
            testCase.verifyTrue(isfile(legacyFilePath))

            % The session saves nothing where the data belongs
            testCase.verifyEqual(userSession.getCurrentUserDataDirectory(), testCase.DefaultDirectory)
            nansen.localpath('user_settings');
            testCase.verifyFalse(isfolder(missingDirectory))
        end

        function testPreferredDirectoryWithoutUserDataIsReported(testCase)
        % Another MATLAB release can have moved the data out of the
        % directory, and the directory stays when it holds other files

            import nansen.internal.user.UserDataLayout

            emptiedDirectory = testCase.createTemporaryDirectory('emptied');
            mkdir(emptiedDirectory)

            testCase.addTeardown(@() testCase.restartOnDefaultDirectory())
            userSession = testCase.restartWithPreference(emptiedDirectory);

            testCase.verifyEqual(userSession.getCurrentUserDataDirectory(), testCase.DefaultDirectory)
            testCase.verifyFalse(isfile(UserDataLayout.getFilePath(emptiedDirectory)))
        end

        function testCatalogIsKeptWhenPreferredDirectoryReturns(testCase)
        % The session that started without the directory has an empty
        % catalog, and must not save it over the one in the directory

            import nansen.internal.user.NansenUserSession

            userName = testCase.createProfile();
            preferredDirectory = testCase.createTemporaryDirectory('returning');
            awayDirectory = [preferredDirectory, '_away'];
            catalogPath = fullfile(preferredDirectory, 'projects', testCase.CATALOG_FILENAME);

            userSession = NansenUserSession.instance(userName, "force", true, ConfirmNewUser=false);
            userSession.setUserDataDirectory(preferredDirectory)
            userSession.getProjectManager().addProject( ...
                "first", "", fullfile(preferredDirectory, 'projects', 'first'))
            NansenUserSession.instance(userName, "reset");

            % The drive is disconnected while the session starts, and
            % connected again while the session runs
            movefile(preferredDirectory, awayDirectory)
            userSession = testCase.verifyWarning( ...
                @() NansenUserSession.instance(userName, "force", true, ConfirmNewUser=false), ...
                'NANSEN:UserSession:UserDataDirectoryUnavailable');
            movefile(awayDirectory, preferredDirectory)

            userSession.getProjectManager().addProject( ...
                "second", "", fullfile(preferredDirectory, 'projects', 'second'))

            S = load(catalogPath, 'projectCatalog');
            testCase.verifyEqual(string({S.projectCatalog.Name}), "first")
        end

        function testDirectoryInUseCanReplaceBrokenPreference(testCase)
        % The preferred directory can be gone for good. Naming the
        % directory that the session uses instead must end the warning.

            missingDirectory = testCase.createTemporaryDirectory('gone');

            testCase.addTeardown(@() testCase.restartOnDefaultDirectory())
            userSession = testCase.restartWithPreference(missingDirectory);

            userSession.setUserDataDirectory("")

            preferenceValue = nansen.internal.user.Preferences.readValue( ...
                nansen.prefdir, "UserDataDirectory");
            testCase.verifyEqual(preferenceValue, "")
            testCase.verifyWarningFree(@() testCase.restartSession())
        end

        function testStartupRepointsOnlyProjectsInMovedFolders(testCase)
        % The move out of the preference directory takes the "projects"
        % folder along. A project folder beside it stays where it is, so
        % its catalog entry must keep naming that place.

            import nansen.config.project.ProjectManager
            import nansen.internal.user.NansenUserSession

            userName = testCase.createProfile();
            preferenceDirectory = NansenUserSession.getPrefdir(userName);
            userDataDirectory = NansenUserSession.getDefaultUserDataDirectory(userName);

            movedName = 'project_in_catalog_folder';
            keptName = 'project_beside_data_folders';
            keptPath = fullfile(preferenceDirectory, keptName);

            projectCatalog = struct( ...
                'Name', {movedName, keptName}, ...
                'ShortName', {movedName, keptName}, ...
                'Description', {'', ''}, ...
                'Path', {fullfile(preferenceDirectory, 'projects', movedName), keptPath});
            catalogPath = ProjectManager.getCatalogPath(preferenceDirectory);
            mkdir(fileparts(catalogPath))
            save(catalogPath, 'projectCatalog')

            output = evalc( ...
                'userSession = NansenUserSession.instance(userName, "force", true, ConfirmNewUser=false);');

            catalog = userSession.getProjectManager().Catalog;
            testCase.verifyEqual({catalog.Path}, ...
                {fullfile(userDataDirectory, 'projects', movedName), keptPath})
            testCase.verifyTrue(contains(output, "moved out of MATLAB's preference directory"))
        end

        function testRemovedEmptyFolderIsNotReportedAsMoved(testCase)
        % An empty folder left in the preference directory is removed, and
        % nothing was moved out of that directory then

            import nansen.internal.user.NansenUserSession

            legacyFolder = fullfile(NansenUserSession.getPrefdir(testCase.UserName), 'settings');

            utility.filewrite(fullfile(nansen.localpath('user_settings'), 'marker.txt'), 'marker')
            mkdir(legacyFolder)

            output = evalc('testCase.restartSession();');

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

            import nansen.internal.user.UserDataLayout

            UserDataLayout.remove(testCase.DefaultDirectory)

            testCase.restartSession();

            testCase.verifyEqual(UserDataLayout.read(testCase.DefaultDirectory), ...
                UserDataLayout.CURRENT_VERSION)
        end

        function testNewProfileGetsTheCurrentLayoutVersion(testCase)
        % A directory that a session creates is in the current layout.
        % Without a version, the next start would run every migration
        % step on it.

            import nansen.internal.user.NansenUserSession
            import nansen.internal.user.UserDataLayout

            newUserName = testCase.createProfile();
            userDataDirectory = NansenUserSession.getDefaultUserDataDirectory(newUserName);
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

        function testUnstoredLayoutVersionDoesNotStopTheSession(testCase)
        % A version file that can not be written is reported, and the session starts

            import nansen.internal.user.UserDataLayout

            temporaryFilePath = UserDataLayout.getFilePath(testCase.DefaultDirectory) ...
                + UserDataLayout.TEMPORARY_FILE_SUFFIX;

            % Teardown runs in reverse order: remove the folder, and start
            % the session again so that it stores the version for the
            % tests that follow
            testCase.addTeardown(@() testCase.restartSession())
            testCase.addTeardown(@() rmdir(temporaryFilePath))

            % A folder in the place of the temporary file makes the write fail
            UserDataLayout.remove(testCase.DefaultDirectory)
            mkdir(temporaryFilePath)

            testCase.verifyWarning(@() testCase.restartSession(), ...
                'NANSEN:UserSession:UserDataLayoutNotStored')
            testCase.verifyEqual(UserDataLayout.read(testCase.DefaultDirectory), 0)
        end

        function testLayoutVersionFollowsTheData(testCase)
        % The directory that no longer holds the data must not claim to be set up

            import nansen.internal.user.UserDataLayout

            newDirectory = testCase.moveUserDataDirectory('versioned');

            testCase.verifyEqual(UserDataLayout.read(newDirectory), UserDataLayout.CURRENT_VERSION)
            testCase.verifyFalse(isfile(UserDataLayout.getFilePath(testCase.DefaultDirectory)))
        end

        function testMovedDataKeepsItsLayoutVersion(testCase)
        % The version tells which migration steps the data has had, so it
        % comes from the directory that held the data, and not from the
        % code that moves it

            import nansen.internal.user.UserDataLayout

            laterVersion = UserDataLayout.CURRENT_VERSION + 1;

            % Teardown runs in reverse order: the data is moved back first
            testCase.addTeardown(@() UserDataLayout.write(testCase.DefaultDirectory))
            UserDataLayout.write(testCase.DefaultDirectory, laterVersion)

            newDirectory = testCase.moveUserDataDirectory('laterlayout');

            testCase.verifyEqual(UserDataLayout.read(newDirectory), laterVersion)
        end

        function testSessionOnCurrentCodeDoesNotAskForARestart(testCase)
            testCase.verifyWarningFree(@() testCase.UserSession.getCurrentUserDataDirectory())
        end

        function testNewerLayoutStopsTheSession(testCase)
        % Checking out older code must not let it write to newer data

            import nansen.internal.user.UserDataLayout

            testCase.addTeardown(@() UserDataLayout.write(testCase.DefaultDirectory))
            UserDataLayout.write(testCase.DefaultDirectory, UserDataLayout.CURRENT_VERSION + 1)

            testCase.verifyError(@() testCase.restartSession(), ...
                'NANSEN:UserSession:UserDataLayoutNewer')
        end

        function testFailedStartLeavesNothingForTheNextStart(testCase)
        % The preferences of a session that failed to start have a
        % listener that calls that session. A later session must not get
        % them, or every change of the current project reports an error.

            import nansen.internal.user.UserDataLayout

            projectName = testCase.ProjectManager.CurrentProject;
            testCase.assumeNotEmpty(projectName)

            testCase.addTeardown(@() UserDataLayout.write(testCase.DefaultDirectory))
            UserDataLayout.write(testCase.DefaultDirectory, UserDataLayout.CURRENT_VERSION + 1)
            testCase.verifyError(@() testCase.restartSession(), ...
                'NANSEN:UserSession:UserDataLayoutNewer')

            UserDataLayout.write(testCase.DefaultDirectory)
            projectManager = testCase.startSession().getProjectManager();

            testCase.verifyWarningFree(@() reselectProject(projectManager, projectName))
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

        function userSession = startSession(testCase)
        %startSession Get the session of the test profile, and start it if none is active
        %
        %   The profile is named, because a call without a name starts a
        %   session of the default profile when no session is active. On a
        %   developer's machine that is the developer's own profile.

            userSession = nansen.internal.user.NansenUserSession.instance( ...
                testCase.UserName, "force", true, ConfirmNewUser=false);
        end

        function userSession = restartSession(testCase)
        %restartSession End the session of the test profile, and start it again

            nansen.internal.user.NansenUserSession.instance(testCase.UserName, "reset");
            userSession = testCase.startSession();
        end

        function userSession = restartWithPreference(testCase, userDataDirectory)
        %restartWithPreference Start the session again with a preference that it can not use
        %
        %   Sets the UserDataDirectory preference without moving the data,
        %   and verifies that the start reports the directory. The caller
        %   adds restartOnDefaultDirectory as teardown.

            preferences = testCase.UserSession.Preferences;
            preferences.UserDataDirectory = string(userDataDirectory);

            userSession = testCase.verifyWarning(@() testCase.restartSession(), ...
                'NANSEN:UserSession:UserDataDirectoryUnavailable');
        end

        function restartOnDefaultDirectory(testCase)
        %restartOnDefaultDirectory Clear the preference, and start the session again
        %
        %   The tests that follow need a session of the test profile whose
        %   project manager reads the default directory.

            warningState = warning('off', 'NANSEN:UserSession:UserDataDirectoryUnavailable');
            restoreWarning = onCleanup(@() warning(warningState));

            userSession = testCase.startSession();
            preferences = userSession.Preferences;
            preferences.UserDataDirectory = "";

            testCase.restartSession();
        end

        function userName = createProfile(testCase)
        %createProfile Name a second throwaway profile, and end the session of the test profile
        %
        %   The profile gets its directories when a test starts a session
        %   for it. Teardown ends that session and removes the directories.
        %   The setup of the next test starts the session of the test
        %   profile again.

            userName = "test_" + string(nansen.util.getuuid());
            testCase.addTeardown(@() testCase.deleteProfile(userName))

            nansen.internal.user.NansenUserSession.instance(testCase.UserName, "reset");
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

        function lockPath = createLockFile(testCase, directory)
        %createLockFile Create the migration lock file, as another MATLAB would

            lockPath = fullfile(directory, testCase.LOCK_FILENAME);

            fclose(fopen(lockPath, 'w'));
            testCase.addTeardown(@() deleteFileIfPresent(lockPath))
        end

        function filePath = createLegacySettingsFile(testCase)
        %createLegacySettingsFile Create a settings file in the preference directory
        %
        %   The folder holding it is one that a session moves out of the
        %   preference directory. Teardown removes the folder.

            import nansen.internal.user.NansenUserSession

            legacyFolder = fullfile(NansenUserSession.getPrefdir(testCase.UserName), 'settings');
            filePath = fullfile(legacyFolder, 'legacy.txt');

            utility.filewrite(filePath, 'legacy')
            testCase.addTeardown(@() rmdir(legacyFolder, "s"))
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

function reselectProject(projectManager, projectName)
%reselectProject Deselect the current project, and select it again

    projectManager.changeProject('', "Verbose", false)
    projectManager.changeProject(projectName, "Verbose", false)
end
