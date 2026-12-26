classdef CreateRoiUserdataTest < matlab.unittest.TestCase
%CreateRoiUserdataTest Unit test for roimanager.utilities.createRoiUserdata
%
%   Runs the function for two rois on a synthetic image stack and checks
%   that it returns the roi images and the roi statistics of each roi.
%   The dF/F is passed in, because computing it with the default method
%   needs the Signal Processing Toolbox.
%
%   Run tests:
%       runtests('nansen.unittest.roimanager.CreateRoiUserdataTest')

    properties (Constant, Access = private)
        ImageSize = [64, 64]
        NumFrames = 100
    end

    methods (Test)

        function testReturnsImagesAndStatsForEachRoi(testCase)
            originalState = rng();
            testCase.addTeardown(@() rng(originalState))
            rng(1, 'twister')

            imArray = rand([testCase.ImageSize, testCase.NumFrames]);
            roiArray = [ ...
                RoI('Circle', [20, 20, 5], testCase.ImageSize), ...
                RoI('Circle', [44, 40, 5], testCase.ImageSize)];
            numRois = numel(roiArray);
            dff = rand(numRois, testCase.NumFrames);

            [roiImages, roiStats] = roimanager.utilities.createRoiUserdata(roiArray, imArray, dff);

            testCase.verifyNumElements(roiImages, numRois)
            testCase.verifyEqual(sort(string(fieldnames(roiImages)))', ...
                ["correlation", "enhancedAverage", "peakDff"])
            testCase.verifyNumElements(roiStats, numRois)
            testCase.verifyTrue(all(isfield(roiStats, ...
                {'ringCorrelation', 'diskCorrelation', 'temporalPeakDff'})))
        end
    end
end
