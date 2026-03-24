-- ProxKeys: Identity key generation functions.
-- Square key format: "x_y_z". Source key format: "squareKey:type:objIdx:cIdx".

local ProxKeys = {}

function ProxKeys.squareKey(square)
    return tostring(square:getX()) .. "_" .. tostring(square:getY()) .. "_" .. tostring(square:getZ())
end

function ProxKeys.squareKeyXYZ(x, y, z)
    return tostring(x) .. "_" .. tostring(y) .. "_" .. tostring(z)
end

function ProxKeys.sourceKey(squareKey, sourceType, objectIndex, containerIndex)
    return squareKey .. ":" .. sourceType .. ":" .. tostring(objectIndex) .. ":" .. tostring(containerIndex)
end

return ProxKeys
