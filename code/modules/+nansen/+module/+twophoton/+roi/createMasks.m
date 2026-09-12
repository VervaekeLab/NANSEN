function cellOfMasks = createMasks(roiArray, varargin)
%createMasks Create a struct array of roimasks for signal extraction
%
%   roiData = prepareMasks(roiArray) returns ...
%
%   roiData = prepareMasks(roiArray, options) returns ...
%
%   INPUTS:
%       roiArray
%       options
%   OUTPUT:
%       cellOfMasks
%
%   Eivind Hennestad | Vervaeke Lab | Sept 2018

%   TODO
%     [ ] fix implementation for only getting subset of rois
%     [ ] function for fissa style mask dilation

    import nansen.module.twophoton.roi.removeSpatialOverlaps
    import nansen.module.twophoton.roi.estimateNeuropilMasks
    import nansen.module.twophoton.roi.splitNeuropilMasks

    % Get default parameters and assertion functions.
    [P, V] = nansen.module.twophoton.roisignals.extract.getDefaultParameters();

    % Parse potential parameters from input arguments
    params = utility.parsenvpairs(P, V, varargin{:});

    % Special case when one roi is selected
    if numel(params.roiInd) == 1
        roiIndGet = roiArray.getNeighboringRoiIndices(params.roiInd);
        params.roiInd = find(roiIndGet == params.roiInd);
    else
        roiIndGet = 1:numel(roiArray);
    end

    roiMaskArrayOrig = cat(3, roiArray(roiIndGet).mask);

    if params.excludeRoiOverlaps
        roiMaskArray = removeSpatialOverlaps(roiMaskArrayOrig, ...
            params.roiInd); % From import
    else
        roiMaskArray = roiMaskArrayOrig(:, :, params.roiInd);
    end

    cellOfMasks = {roiMaskArray};

    if ~params.createNeuropilMask
        return
    end

    neuropilMaskArray = estimateNeuropilMasks(roiMaskArrayOrig, ...
        roiInd=params.roiInd, ...
        imageMask=params.imageMask, ...
        excludeRoiFromNeuropil=params.excludeRoiFromNeuropil, ...
        neuropilExpansionFactor=params.neuropilExpansionFactor, ...
        cellNeuropilSeparation=params.cellNeuropilSeparation);

    if params.numNeuropilSlices > 1
        neuropilMasks = splitNeuropilMasks(neuropilMaskArray, ...
            roiMaskArrayOrig, params.numNeuropilSlices);
    else
        neuropilMasks = {neuropilMaskArray};
    end

    cellOfMasks = [cellOfMasks, neuropilMasks];
end
