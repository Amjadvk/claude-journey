// The smaller copies of a picture (its mip levels), each half as large as the one before: what a blit's generateMipmaps makes, as steps of
// one compute pass (see Halves in Engine.swift).
kernel void half_cs(texture2d<float> from [[texture(0)]], texture2d<float, access::write> to [[texture(1)]], uint2 p [[thread_position_in_grid]]) {
  to.write(from.sample(linClamp, (float2(p) + 0.5) / float2(to.get_width(), to.get_height())), p);
}
