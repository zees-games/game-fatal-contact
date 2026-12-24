extends RefCounted

## The shade's floor in a built-in map's bake: a lightmapped box takes no ambient, so a face under
## the catwalk drew near black. Texels are patched in the .res file's own bytes, because a headless
## process can neither read a lightmap texture through the engine nor save one back.

## Linear light no baked texel is darker than, tinted by the map's ambient colour.
const FLOOR := 0.12
## FileAccessCompressed's layout: magic, mode, block size, length, block sizes, blocks, magic.
const MAGIC := "RSCC"
const HEADER := 16
## The byte array's type tag in a binary resource.
const VARIANT_BYTE_ARRAY := 31


## One texel lifted: in quadrature, so lit texels barely move and the shade keeps its gradient.
static func lift(texel: Color, tint: Color) -> Color:
	return Color(
		sqrt(texel.r * texel.r + tint.r * tint.r),
		sqrt(texel.g * texel.g + tint.g * tint.g),
		sqrt(texel.b * texel.b + tint.b * tint.b))


## [param ambient] as a light of luminance [constant FLOOR].
static func floor_colour(ambient: Color) -> Color:
	var linear := ambient.srgb_to_linear()
	return linear * (FLOOR / maxf(linear.get_luminance(), 0.001))


## The bake at [param path] unpacked: [code]bytes[/code], [code]block[/code] (the block size)
## and [code]layers[/code], each an [code]offset[/code], [code]length[/code] and
## [code]width[/code] of RGB9E5 texels. Empty when the file is not a bake of that shape.
static func read(path: String) -> Dictionary:
	var file := FileAccess.get_file_as_bytes(path)
	if file.size() < HEADER or file.slice(0, 4).get_string_from_ascii() != MAGIC:
		return {}
	var mode := file.decode_u32(4)
	var block := file.decode_u32(8)
	var total := file.decode_u32(12)
	@warning_ignore("integer_division")
	var count := total / block + 1
	var at := HEADER + 4 * count
	var bytes := PackedByteArray()
	for i in count:
		var packed := file.decode_u32(HEADER + 4 * i)
		var size := mini(block, total - i * block)
		if size > 0:
			bytes.append_array(file.slice(at, at + packed).decompress(size, mode))
		at += packed
	if bytes.size() != total:
		return {}
	return {"bytes": bytes, "block": block, "mode": mode, "layers": _layers(bytes)}


## Every image in [param bytes]: a `data` key holding a byte array of RGB9E5 texels.
static func _layers(bytes: PackedByteArray) -> Array:
	var out := []
	var at := bytes.find(0x64)  # "d"
	while at >= 0 and at + 13 < bytes.size():
		if bytes.slice(at, at + 5) == PackedByteArray([0x64, 0x61, 0x74, 0x61, 0]):
			# The key's name, unpadded, then the type and the length.
			var head := at + 5
			if bytes.decode_u32(head) == VARIANT_BYTE_ARRAY:
				var length := bytes.decode_u32(head + 4)
				var offset := head + 8
				var width := _width_before(bytes, at)
				if width > 0 and length % (width * 4) == 0:
					out.append({"offset": offset, "length": length, "width": width})
					at = offset + length - 1
		at = bytes.find(0x64, at + 1)
	return out


## The `width` key written last before [param at]: an image's keys are saved ahead of its data.
static func _width_before(bytes: PackedByteArray, at: int) -> int:
	var key := "width".to_ascii_buffer()
	for start in range(at - key.size(), maxi(at - 256, 0), -1):
		if bytes.slice(start, start + key.size()) == key:
			return bytes.decode_u32(start + 10)
	return 0


## Writes what [method read] returned back to [param path].
static func write(path: String, bake: Dictionary) -> bool:
	var bytes: PackedByteArray = bake["bytes"]
	var block: int = bake["block"]
	var sizes := PackedByteArray()
	var blocks := PackedByteArray()
	@warning_ignore("integer_division")
	var count := bytes.size() / block + 1
	sizes.resize(4 * count)
	for i in count:
		var packed := bytes.slice(i * block, mini((i + 1) * block, bytes.size())).compress(bake["mode"])
		sizes.encode_u32(4 * i, packed.size())
		blocks.append_array(packed)
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return false
	file.store_buffer(MAGIC.to_ascii_buffer())
	file.store_32(bake["mode"])
	file.store_32(block)
	file.store_32(bytes.size())
	file.store_buffer(sizes)
	file.store_buffer(blocks)
	file.store_buffer(MAGIC.to_ascii_buffer())
	return file.get_error() == OK


## Lifts every texel of the bake at [param path]; one already lifted is left alone.
static func apply(path: String, ambient: Color) -> bool:
	var bake := read(path)
	if bake.is_empty() or (bake["layers"] as Array).is_empty():
		return false
	var bytes: PackedByteArray = bake["bytes"]
	var tint := floor_colour(ambient)
	var darkest := INF
	for layer: Dictionary in bake["layers"]:
		for at in range(layer["offset"], layer["offset"] + layer["length"], 4):
			darkest = minf(darkest, Color.from_rgbe9995(bytes.decode_u32(at)).get_luminance())
	if darkest >= FLOOR * 0.95:
		return true
	var out := bytes.slice(0, bake["layers"][0]["offset"])
	var done := out.size()

	for layer: Dictionary in bake["layers"]:
		var offset: int = layer["offset"]
		var length: int = layer["length"]
		var width: int = layer["width"]
		@warning_ignore("integer_division")
		var image := Image.create_from_data(width, length / (width * 4), false,
			Image.FORMAT_RGBE9995, bytes.slice(offset, offset + length))

		for y in image.get_height():
			for x in width:
				image.set_pixel(x, y, lift(image.get_pixel(x, y), tint))

		out.append_array(bytes.slice(done, offset))
		out.append_array(image.get_data())
		done = offset + length

	out.append_array(bytes.slice(done))
	bake["bytes"] = out
	return write(path, bake)
