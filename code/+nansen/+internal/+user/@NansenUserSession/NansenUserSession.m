classdef NansenUserSession < handle
% NansenUserSession - Interface for managing a user session in NANSEN
%
%   This class is activated when a user runs nansen, and handles all the
%   user-specific customization for nansen. It saves all changes the user
%   makes during a session and restores them when a the user starts a new
%   session at a later time. It should work behind the scenes, but users
%   are free to interact with it directly.
%
%   Note: Each user has a separate profile, holding that user's
%   preferences and projects. Only one profile is active at a time.
%
%   Syntax:
%       nansen.internal.user.NansenUserSession.instance() returns a
%       UserSession instance.

%   This class provides a singleton instance containing the following
%   components:
%       - Preferences
%       - ProjectManager
%       - AddonManager

% Todo:
%   [ ] Clear projectmanager instance when user session is deleted
%   [ ] Add DataManager app when it is initialized and shut it down
%   properly when a user session is ended.
%   [ ] If DataManager app is shut down independently, DataManagerApp
%   property should be reset

    properties (SetAccess = immutable) % Public
        CurrentUserName = "default"
        Preferences nansen.internal.user.Preferences
    end

    properties (Dependent, SetAccess = private)
        CurrentProject
    end

    properties (Access = private)
        AddonManager nansen.config.addons.AddonManager
        ProjectManager nansen.config.project.ProjectManager
        DataManagerApp % App of type nansen.App.
        % NB: Can not specify type for property, because the nansen.App
        % class depends on the Widgets Toolbox which might not be installed
        % when creating a UserSession for the first time.
    end

    properties (Access = private)
        SessionUUID
        PreferenceDirectory
        PreferenceListenerState (1,1) struct
        ProjectChangedListener
    end

    properties (Access = private)
        SkipProjectCheck = false
    end

    properties (Constant, Access = private)
        DEFAULT_USER_NAME = "default"
        LOG_UUID = false;
    end

    properties (Constant, Access = private)
        SINGLETON_NAME = "NansenUserSessionSingleton"
    end

    methods (Static)
        %instance Return a singleton instance of the NansenUserSession
        obj = instance(userName, mode, skipProjectCheck, options) % Method in separate file

        function reset()
            singletonName = nansen.internal.user.NansenUserSession.SINGLETON_NAME;
            if isappdata(0, singletonName)
                delete( getappdata(0, singletonName) )
                rmappdata(0, singletonName)
            end
        end
    end

    methods % Set/get methods for dependent properties
        function set.CurrentProject(obj, newValue)
            obj.Preferences.CurrentProjectName = newValue;
        end

        function project = get.CurrentProject(obj)
            project = obj.ProjectManager.CurrentProject;
        end
    end

    methods
        function am = getAddonManager(~)
        %getAddonManager Get the AddonManager singleton.
            warning("NANSEN:UserSession:DeprecatedMethod", ...
                "Deprecated - use nansen.AddonManager() directly")
            am = nansen.AddonManager();
        end

        function pm = getProjectManager(obj)
            pm = obj.ProjectManager;
        end

        function setDataManagerApp(obj, app)
            assert(isa(app, 'nansen.App'), 'DataManager must be of type ''nansen.App''')
            obj.DataManagerApp = app;
        end

        function assertProjectsAvailable(obj)
            if obj.ProjectManager.NumProjects == 0
                error('Nansen:NoProjectsAvailable', ...
                    'No projects exist. Please run nansen.setup to configure a project')
            end
        end
    end

    methods (Access = private) % Structors

        function obj = NansenUserSession(userName, skipProjectCheck)
        % NansenUserSession - Constructor method

            import nansen.config.project.ProjectManager
            obj.CurrentUserName = userName;
            obj.SkipProjectCheck = skipProjectCheck;

            obj.Preferences = obj.initializePreferences();
            preferenceDirectory = obj.getPrefdir(obj.CurrentUserName);

            obj.preStartup()

            obj.AddonManager = nansen.AddonManager();
            obj.ProjectManager = ProjectManager.instance(preferenceDirectory, 'reset');

            obj.postStartup()
            obj.SessionUUID = nansen.util.getuuid();
        end

        function delete(obj)

            if ~isempty(obj.DataManagerApp)
            end

            delete(obj.ProjectManager)
            delete(obj.Preferences)

            if obj.LOG_UUID
                userName = obj.CurrentUserName;
                fprintf('Closed NANSEN user session for user "%s" (%s).\n', userName, obj.SessionUUID)
            end
        end
    end

    methods (Access = private) % Initialization procedures

        function prefs = initializePreferences(obj)
            prefdir = obj.getPrefdir(obj.CurrentUserName);
            obj.PreferenceDirectory = prefdir;
            % Return preferences, they can only be assigned in constructor
            prefs = nansen.internal.user.Preferences(prefdir);

            addlistener(prefs, 'CurrentProjectName', 'PostSet', ...
                @obj.onCurrentProjectChangedInPreferences);

            obj.PreferenceListenerState.CurrentProjectName = ...
                matlab.lang.OnOffSwitchState('on');
        end

        function preStartup(obj)
        % preStartup - Run procedures that need to execute before startup.
            obj.runPreStartupUpdateActions()
        end

        function postStartup(obj)
        % postStartup - Run procedures that need to execute after startup.

            % Check that projects are available
            if ~obj.SkipProjectCheck
                try
                    obj.assertProjectsAvailable()
                catch ME
                    warning(ME.identifier, '%s', ME.message)
                end
            end

            addlistener(obj.ProjectManager, 'CurrentProjectChanged', ...
                @obj.onCurrentProjectChangedInProjectManager);

            currentProject = obj.Preferences.CurrentProjectName;
            if ~isempty(currentProject)
                try
                    obj.ProjectManager.setProject(currentProject)
                catch ME
                    warning(ME.message)
                end
            end

            % Note: important that this happens last
            % obj.runPostStartupUpdateActions()

            % Check that Addons are on path.

            % Check that dependencies are installed
            nansen.internal.setup.checkWidgetsToolboxVersion()
        end

        function activatePreferenceListener(obj, preferenceName)
            obj.PreferenceListenerState.(preferenceName) = ...
                matlab.lang.OnOffSwitchState('on');
        end

        function deactivatePreferenceListener(obj, preferenceName)
            obj.PreferenceListenerState.(preferenceName) = ...
                matlab.lang.OnOffSwitchState('off');
        end

        function tf = isPreferenceListenerActive(obj, preferenceName)
            tf = logical(obj.PreferenceListenerState.(preferenceName));
        end
    end

    methods (Access = private) % Callbacks

        function onCurrentProjectChangedInPreferences(obj, ~, ~)
        % Set new current project in project manager.
            if obj.isPreferenceListenerActive('CurrentProjectName')
                newProjectName = char(string(obj.Preferences.CurrentProjectName));
                currentProjectName = char(string(obj.ProjectManager.CurrentProject));
                if strcmp(newProjectName, currentProjectName)
                    return
                end
                obj.ProjectManager.setProject(newProjectName)
            end
        end

        function onCurrentProjectChangedInProjectManager(obj, ~, evt)
        % Update value for current project in preferences. Make sure that
        % this is not triggering an event, to avoid infinite update loop.
            obj.deactivatePreferenceListener('CurrentProjectName')
            cleanupObj = onCleanup(@() obj.activatePreferenceListener('CurrentProjectName'));
            obj.Preferences.CurrentProjectName = evt.NewProjectName;
        end
    end

    methods (Access = private) % Internal actions

        function runPreStartupUpdateActions(obj)
        % runPreStartupUpdateActions - Run upgrade actions

        % The actions here should be a one-time thing. Sometimes changes
        % are made to the code which influence user data, and these actions
        % update userdata if necessary.

            % Move _userdata folder from the nansen repository folder to
            % MATLAB's pref dir in order to avoid having preferences saved
            % in the reposiory folder.
            if isfolder(fullfile(nansen.rootpath, '_userdata'))
                obj.assertInstallationIsComplete()
                nansen.internal.refactor.migrateUserdata(obj)
            end

            if contains( getpref('NansenSetup', 'DefaultProjectPath', ''), fullfile(nansen.rootpath, '_userdata'))
                rmpref('NansenSetup', 'DefaultProjectPath')
            end
        end

        function assertInstallationIsComplete(~)
        %assertInstallationIsComplete Stop a migration before it changes anything
        %
        %   The migration deletes the _userdata folder, and the project
        %   upgrade that follows it needs all of NANSEN and its toolboxes.
        %
        %   Throws:
        %       NANSEN:Setup:InstallationIncomplete

            % The add-on manager puts the toolboxes that it tracks on the
            % search path, and the session has not created it yet.
            nansen.config.addons.AddonManager.instance();

            problems = nansen.internal.setup.findInstallationProblems();

            if ~isempty(problems)
                error("NANSEN:Setup:InstallationIncomplete", ...
                    "NANSEN has to move your user data out of its ""_userdata"" folder, " + ...
                    "but this installation is not complete:\n%s\nYour data has not " + ...
                    "been changed. Run nansen_install, which is in ""%s"", and start " + ...
                    "NANSEN again.", ...
                    strjoin("  " + problems, newline), nansen.rootpath())
            end
        end

        function runPostConstructionUpdateActions(obj)
        % runPostStartupUpdateActions - Are actions needed due to update?
        %
        % The actions here should be a one-time thing. Sometimes changes
        % are made to the code which influence user data, and these actions
        % update userdata if necessary.

        % Note: This method will be and should only be called from the
        % static instance method. This is because some of the procedures
        % below might depend on the user session itself, so the singleton
        % instance must have been created when this method is called to
        % prevent an infinite recursion sequence.

            if obj.AddonManager.existExternalToolboxInRepository()
                obj.AddonManager.moveExternalToolboxes() % Todo: Remove
            end

            obj.ProjectManager.checkProjectsExist()

            if obj.ProjectManager.hasUnversionedProjects()
                obj.ProjectManager.upgradeProjects()
            end

            if ispref('Nansen', 'CurrentProject')
                currentProject = getpref('Nansen', 'CurrentProject');
                try
                    obj.ProjectManager.changeProject(currentProject)
                catch
                    warning("NANSEN:UserSession:ChangeProjectFailed", ...
                        "Failed to change project to `%s` for user `%s`", ...
                        currentProject, obj.CurrentUserName)
                end
                rmpref('Nansen', 'CurrentProject');
                rmpref('Nansen', 'CurrentProjectPath');
            end
        end
    end

    methods (Static)
        % Why is this static
        function preferenceDirectory = getPrefdir(userName)
            if ~nargin || isempty(userName)
                warning('No username given, returning prefdir for default user')
                className = mfilename('class');
                userName = nansen.internal.introspection.getConstantPropertyValue(className, 'DEFAULT_USER_NAME');
            end
            userRootDirectory = ...
                nansen.internal.user.NansenUserSession.getUserRootDirectory();
            preferenceDirectory = fullfile(userRootDirectory, userName);
        end

        function userRootDirectory = getUserRootDirectory()
        % getUserRootDirectory - Get the directory holding every user profile
        %
        %   Each user profile is a subdirectory of this directory, named
        %   after the user.

            userRootDirectory = fullfile(prefdir, 'Nansen');
        end

        function userNames = listUserNames()
        % listUserNames - List user profiles that exist on this computer
        %
        %   userNames = listUserNames() returns a sorted string array with
        %   the name of every user profile which has a preference directory.

            userRootDirectory = ...
                nansen.internal.user.NansenUserSession.getUserRootDirectory();

            if ~isfolder(userRootDirectory)
                userNames = string.empty(1, 0);
                return
            end

            listing = dir(userRootDirectory);
            listing = listing([listing.isdir]);

            userNames = reshape(string({listing.name}), 1, []);
            userNames(startsWith(userNames, ".")) = []; % Drop "." and ".."
            userNames = sort(userNames);
        end

        function tf = isExistingUser(userName)
        % isExistingUser - Check whether a user profile exists on this computer
        %
        %   tf = isExistingUser(userName) returns true if a profile with
        %   exactly this name exists.
        %
        %   The names are compared directly rather than by testing whether
        %   the preference directory exists. On macOS and Windows the file
        %   system matches names case insensitively, so isfolder would
        %   accept "John" as the existing profile "john" and the session
        %   would then run under a name that does not match the profile
        %   directory it reads and writes.

            arguments
                userName (1,1) string
            end
            userNames = nansen.internal.user.NansenUserSession.listUserNames();
            tf = any(userNames == userName);
        end
    end

    methods (Static, Access = private)

        function tf = askYesNo(message)
        % askYesNo - Ask the user a yes/no question in the command window
        %
        %   tf = askYesNo(message) displays message followed by a "(y/N)"
        %   prompt, and returns true for yes and false for no. An empty
        %   answer counts as no.
        %
        %   Throws NANSEN:UserSession:UnexpectedInput if the answer is
        %   neither.

            arguments
                message (1,1) string
            end

            fprintf(newline)
            answer = string( input(char(message + newline + "(y/N): "), 's') );
            fprintf(newline)

            switch lower(strtrim(answer))
                case {"y", "yes"}
                    tf = true;
                case {"n", "no", ""}
                    tf = false;
                otherwise
                    error("NANSEN:UserSession:UnexpectedInput", ...
                        "Unexpected input '%s'. Enter 'y' or 'n'.", answer)
            end
        end

        function confirmNewUserProfile(userName)
        % confirmNewUserProfile - Confirm creation of an unknown user profile
        %
        %   Starting a session for a user name that does not exist silently
        %   creates a new user profile, so a typo in the name leaves an
        %   unwanted profile behind. Ask for confirmation before that
        %   happens and list the profiles that already exist, so a
        %   misspelled name is easy to spot.
        %
        %   Throws NANSEN:UserSession:UserProfileCreationAborted if the user
        %   declines to create the profile, and
        %   NANSEN:UserSession:UserNameCaseMismatch if a profile exists whose
        %   name differs from userName only by capitalisation.

            arguments
                userName (1,1) string
            end

            import nansen.internal.user.NansenUserSession

            % The default profile is created implicitly the first time
            % nansen runs, so it never needs to be confirmed.
            if userName == NansenUserSession.DEFAULT_USER_NAME
                return
            end

            if NansenUserSession.isExistingUser(userName)
                return
            end

            existingUserNames = NansenUserSession.listUserNames();

            % On macOS and Windows the file system matches names case
            % insensitively, so a profile for a name that differs from an
            % existing one only by capitalisation would share the existing
            % profile's directory under another name. Such a name is
            % refused, also in a non-interactive session.
            similarUserNames = existingUserNames( ...
                lower(existingUserNames) == lower(userName));
            if ~isempty(similarUserNames)
                error("NANSEN:UserSession:UserNameCaseMismatch", ...
                    "No NANSEN user profile named '%s' exists, but the " + ...
                    "profile '%s' differs from it only by capitalisation. " + ...
                    "Profile names are case sensitive. Start the session " + ...
                    "with the name '%s'.", userName, similarUserNames(1), ...
                    similarUserNames(1))
            end

            % Nobody is present to answer in a non-interactive session.
            if batchStartupOptionUsed
                return
            end

            messageLines = "No NANSEN user profile named '" + userName + "' exists.";

            if isempty(existingUserNames)
                messageLines(end+1) = "No user profiles exist on this computer yet.";
            else
                messageLines(end+1) = "Existing user profiles: " + ...
                    strjoin(existingUserNames, ", ");
            end

            messageLines(end+1) = "Do you want to create a new user profile named '" + ...
                userName + "'?";

            if ~NansenUserSession.askYesNo( strjoin(messageLines, newline) )
                error("NANSEN:UserSession:UserProfileCreationAborted", ...
                    "Creation of the user profile '%s' was aborted. " + ...
                    "Start a session using the name of an existing user profile.", ...
                    userName)
            end
        end
    end
end
