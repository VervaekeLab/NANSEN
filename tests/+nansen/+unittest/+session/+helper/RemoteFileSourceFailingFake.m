classdef RemoteFileSourceFailingFake < nansen.dataio.RemoteFileSource
%RemoteFileSourceFailingFake - A source of online files whose download fails
%
%   An empty file counts as online only. download raises the error
%   NANSEN:Test:DownloadFailed and leaves the placeholder, as the contract
%   of RemoteFileSource asks of a failed download.

    methods
        function obj = RemoteFileSourceFailingFake(rootPath)
            obj@nansen.dataio.RemoteFileSource(rootPath)
        end

        function tf = isOnlineOnly(~, filePath)
            fileInfo = dir(filePath);
            tf = fileInfo.bytes == 0;
        end

        function download(~, ~)
            error('NANSEN:Test:DownloadFailed', 'The download failed.')
        end
    end
end
