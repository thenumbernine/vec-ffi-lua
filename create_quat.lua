local ffi = require 'ffi'
local suffixes = require 'vec-ffi.suffix'

return function(ctype)
	local ctype = ffi.typeof(ctype)
	local ctypename = tostring(ctype):match'^ctype<(.*)>$'
	local suffix = suffixes[ctypename]
	return require 'vec-ffi.create_vec'{
		dim = 4,
		ctype = ctype,

		-- manually-named vectypes == don't cache this for matrix operations
		vectype = 'quat'..suffix,

		-- create the 3type associated with our quat 4type
		vec3require = 'vec-ffi.vec3'..suffix,

--[[
TODO allow self.references somehow
how about a callback to modify cl?
but then you need to pass in the whole function environment ...

TODO naming convention
- static methods
- components in vs objects in
- store in self vs return new object
--]]
		classCode = [[
local vec3 = require '<?=vec3require?>'

-- unpacked multiply for no new allocations
local function mul_unpack(qx,qy,qz,qw, rx,ry,rz,rw)
	local a = (qw + qx) * (rw + rx)
	local b = (qz - qy) * (ry - rz)
	local c = (qx - qw) * (ry + rz)
	local d = (qy + qz) * (rx - rw)
	local e = (qx + qz) * (rx + ry)
	local f = (qx - qz) * (rx - ry)
	local g = (qw + qy) * (rw - rz)
	local h = (qw - qy) * (rw + rz)
	return
		a - .5 * ( e + f + g + h),
		-c + .5 * ( e - f + g - h),
		-d + .5 * ( e - f - g + h),
		b + .5 * (-e - f + g + h)

end
-- store as a static method
cl.mul_unpack = mul_unpack

-- multiply left & store in self
cl.mulLTo = function(self, qx, qy, qz, qw)
	self.x, self.y, self.z, self.w = mul_unpack(qx, qy, qz, qw, self.x, self.y, self.z, self.w)
	return self
end

-- multiply right & store in self
cl.mulRTo = function(self, qx, qy, qz, qw)
	self.x, self.y, self.z, self.w = mul_unpack(self.x, self.y, self.z, self.w, qx, qy, qz, qw)
	return self
end

cl.mul = function(q, r, res)
	if not res then res = metatype() end

	if type(q) == 'number' then
		-- ... then r better be a quat ...
		q, r = r, q
	end
	if type(r) == 'number' then
		res.x = r * q.x
		res.y = r * q.y
		res.z = r * q.z
		res.w = r * q.w
	else
		res.x, res.y, res.z, res.w = mul_unpack(q.x, q.y, q.z, q.w, r.x, r.y, r.z, r.w)
	end
	return res
end

cl.__mul = cl.mul

cl.__div = function(a,b)
	return a * b:conjugate() / b:lenSq()
end

-- in degrees
cl.toAngleAxis = function(self, res)
	if not res then res = metatype() end

	local cosom = math.clamp(self.w, -1, 1)

	local halfangle = math.acos(cosom)
	local scale = math.sin(halfangle)

	if scale >= -.00001 and scale <= .00001 then
		res.x = 0
		res.y = 0
		res.z = 1
		res.w = 0
	else
		scale = 1 / scale
		res.x = self.x * scale
		res.y = self.y * scale
		res.z = self.z * scale
		res.w = halfangle * 360 / math.pi
	end

	return res
end

-- TODO epsilon-test this?  so no nans?
-- TODO no more degrees.
local function fromAngleAxisComp(x,y,z,degrees)
	local vlen = math.sqrt(x*x + y*y + z*z)
	local radians = math.rad(degrees)
	local costh = math.cos(radians / 2)
	local sinth = math.sin(radians / 2)
	local vscale = sinth / vlen
	return
		x * vscale,
		y * vscale,
		z * vscale,
		costh

end
cl.fromAngleAxisComp = fromAngleAxisComp

function cl.fromAngleAxis(q, x, y, z, degrees)
	q.x, q.y, q.z, q.w = fromAngleAxisComp(x, y, z, degrees)
	return q
end

-- axes, component-based

local function xAxisComp(qx, qy, qz, qw)
	return
		1 - 2 * (qy * qy + qz * qz),
		2 * (qx * qy + qz * qw),
		2 * (qx * qz - qw * qy)
end
cl.xAxisComp = xAxisComp

local function yAxisComp(qx, qy, qz, qw)
	return
		2 * (qx * qy - qw * qz),
		1 - 2 * (qx * qx + qz * qz),
		2 * (qy * qz + qw * qx)
end
cl.yAxisComp = yAxisComp

local function zAxisComp(qx, qy, qz, qw)
	return
		2 * (qx * qz + qw * qy),
		2 * (qy * qz - qw * qx),
		1 - 2 * (qx * qx + qy * qy)
end
cl.zAxisComp = zAxisComp

-- axes, on self, returning unpacked values

function cl.xAxisUnpack(q)
	return xAxisComp(q.x, q.y, q.z, q.w)
end
function cl.yAxisUnpack(q)
	return yAxisComp(q.x, q.y, q.z, q.w)
end
function cl.zAxisUnpack(q)
	return zAxisComp(q.x, q.y, q.z, q.w)
end

-- axes, returning an object

cl.xAxis = function(q, res)
	if not res then res = vec3() end
	res.x, res.y, res.z = xAxisComp(q.x, q.y, q.z, q.w)
	return res
end
cl.yAxis = function(q, res)
	if not res then res = vec3() end
	res.x, res.y, res.z = yAxisComp(q.x, q.y, q.z, q.w)
	return res
end
cl.zAxis = function(q, res)
	if not res then res = vec3() end
	res.x, res.y, res.z = zAxisComp(q.x, q.y, q.z, q.w)
	return res
end


-- TODO instead of a table-of-vec3's, how about a vec3-of-vec3's?
cl.toMatrix = function(q, mat)
	if not mat then mat = {} end
	mat[1] = metatype.xAxis(q, mat[1])
	mat[2] = metatype.yAxis(q, mat[2])
	mat[3] = metatype.zAxis(q, mat[3])
	return mat
end

-- vec-ffi's quat's fromMatrix uses col-major Lua-table-of-vec3s (just like 'toMatrix')
-- https://math.stackexchange.com/a/3183435/206369
cl.fromMatrix = function(q, mat)
	local m00, m01, m02 = mat[1]:unpack()
	local m10, m11, m12 = mat[2]:unpack()
	local m20, m21, m22 = mat[3]:unpack()
	local t
	if m22 < 0 then
		if m00 > m11 then
			t = 1 + m00 - m11 - m22
			q.x = t
			q.y = m01+m10
			q.z = m20+m02
			q.w = m12-m21
		else
			t = 1 - m00 + m11 - m22
			q.x = m01+m10
			q.y = t
			q.z = m12+m21
			q.w = m20-m02
		end
	else
		if m00 < -m11 then
			t = 1 - m00 - m11 + m22
			q.x = m20+m02
			q.y = m12+m21
			q.z = t
			q.w = m01-m10
		else
			t = 1 + m00 + m11 + m22
			q.x = m12-m21
			q.y = m20-m02
			q.z = m01-m10
			q.w = t
		end
	end
	assert(t, "somehow we missed this")
	q.x = q.x * .5 / math.sqrt(t)
	q.y = q.y * .5 / math.sqrt(t)
	q.z = q.z * .5 / math.sqrt(t)
	q.w = q.w * .5 / math.sqrt(t)
	return q
end

cl.rotate = function(self, v, res)
	res = res or vec3()
	-- TODO get rid of the extra object creations
	local v4 = self * metatype(v.x, v.y, v.z, 0) * self:conjugate()
	res.x = v4.x
	res.y = v4.y
	res.z = v4.z
	return res
end

function cl:conjugate(res)
	res = res or metatype()
	res.x = -self.x
	res.y = -self.y
	res.z = -self.z
	res.w = self.w
	return res
end

cl.normalizeEpsilon = 1e-7

function cl:normalize(res, eps)
	eps = eps or cl.normalizeEpsilon
	res = res or metatype()
	local lenSq = self:normSq()
	if lenSq < eps*eps then
		res.x = 0
		res.y = 0
		res.z = 0
		res.w = 1
	else
		local invlen = 1 / math.sqrt(lenSq)
		res.x = self.x * invlen
		res.y = self.y * invlen
		res.z = self.z * invlen
		res.w = self.w * invlen
	end
	return res
end


function cl.slerp(res, from, to, t)
	res = res or metatype()
	local cosom = from:dot(to)

	local sign = 1
	if cosom < 0 then
		cosom = -cosom
		sign = -sign
	end

	local scale0, scale1
	if cosom < (1 - 1e-5) then
		local omega = math.acos(cosom)
		local sinom = math.sin(omega)
		scale0 = math.sin((1 - t) * omega) / sinom
		scale1 = math.sin(t * omega) / sinom
	else
		scale0 = 1 - t
		scale1 = t
	end
	scale1 = scale1 * sign

	res.x = from.x * scale0 + to.x * scale1
	res.y = from.y * scale0 + to.y * scale1
	res.z = from.z * scale0 + to.z * scale1
	res.w = from.w * scale0 + to.w * scale1
	return res
end


]],
	}
end
