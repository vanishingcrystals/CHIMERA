// common.inc - shared camera, lighting and materials for every CHIMERA render.
// Units: 1 POV unit = 1 mm. Faceplate lies in the XY plane, surface at z = 0,
// objects protrude toward the camera (negative z). Spec y-down is negated to POV y-up.
// All renders use the SAME parallel key light direction, so separately rendered
// sprites composite without lighting mismatch.

global_settings { assumed_gamma 1.0 max_trace_level 8 }

#declare KEY_DIR  = vnormalize(<-0.50, 0.62, -0.60>);   // upper-left, ~37° above the plate
#declare FILL_DIR = vnormalize(< 0.55,-0.35, -0.75>);

// Orthographic top-down camera over a window of W x H mm centred on C (POV coords)
#macro TopCam(C, W, H)
  camera { orthographic location C + <0,0,-600> look_at C right <W,0,0> up <0,H,0> }
#end

#macro Lights(C)
  light_source { C + KEY_DIR*2000 color rgb 1.18 parallel point_at C
    area_light <90,0,0>, <0,90,0>, 5, 5 adaptive 1 jitter orient circular }
  light_source { C + FILL_DIR*2000 color rgb 0.20 parallel point_at C shadowless }
  // a soft top light so dished and spun surfaces read
  light_source { C + <0,0,-2000> color rgb 0.16 parallel point_at C shadowless }
#end

// Studio surround: seen ONLY in reflections (no_image), so +UA keeps a transparent background
sphere { 0, 8000 hollow no_image no_shadow
  texture { pigment { gradient y scale 16000 translate -8000*y color_map {
    [0.00 color srgb <0.10,0.10,0.09>]
    [0.47 color srgb <0.36,0.35,0.32>]
    [0.56 color srgb <0.98,0.96,0.92>]
    [0.64 color srgb <0.62,0.60,0.56>]
    [0.80 color srgb <0.34,0.33,0.31>]
    [1.00 color srgb <0.22,0.21,0.20>] } }
    finish { ambient 0 emission 1 diffuse 0 } } }
background { color rgbt <0,0,0,1> }

// ---------- materials ----------
#declare M_Phenolic = material { texture {     // charcoal knob body
  pigment { color srgb <0.175,0.168,0.158> }
  normal  { bumps 0.012 scale 0.08 }
  finish  { ambient 0.0 emission 0 diffuse 0.72 specular 0.42 roughness 0.012
            reflection { 0.04, 0.10 fresnel on } conserve_energy } }
  interior { ior 1.5 } }

#declare M_SpunAlu = material { texture {      // concentric turned aluminium
  pigment { color srgb <0.80,0.80,0.78> }
  normal  { onion 0.32 scale 0.11 }
  finish  { ambient 0 diffuse 0.42 specular 0.75 roughness 0.006 metallic 0.8
            reflection { 0.34 metallic } brilliance 1.6 } } }

#declare M_SatinAlu = material { texture {
  pigment { color srgb <0.76,0.76,0.74> }
  normal  { bumps 0.03 scale <2,0.02,0.02> }
  finish  { ambient 0 diffuse 0.55 specular 0.45 roughness 0.02 metallic 0.6 reflection { 0.18 metallic } } } }

#declare M_Steel = material { texture {        // stainless screws, toggle hardware
  pigment { color srgb <0.70,0.70,0.69> }
  finish  { ambient 0 diffuse 0.32 specular 0.8 roughness 0.004 metallic 1 reflection { 0.48 metallic } brilliance 2 } } }

#declare M_Chrome = material { texture {
  pigment { color srgb <0.86,0.86,0.85> }
  finish  { ambient 0 diffuse 0.12 specular 0.95 roughness 0.0015 metallic 1 reflection { 0.72 metallic } } } }

#declare M_Paint_Cream = material { texture {  // in-fill of engraved index lines
  pigment { color srgb <0.90,0.85,0.74> } finish { ambient 0 diffuse 0.85 specular 0.1 roughness 0.05 } } }

#declare M_Paint_Cherry = material { texture { // Red Mercury cherry, albedo [0.76,0.03,0.08]
  pigment { color srgb <0.76,0.03,0.08> } finish { ambient 0 diffuse 0.85 specular 0.15 roughness 0.04 } } }

#declare M_Bezel = material { texture {        // anodised dark bezel
  pigment { color srgb <0.205,0.196,0.180> }
  normal  { bumps 0.02 scale 0.05 }
  finish  { ambient 0 diffuse 0.6 specular 0.25 roughness 0.03 reflection { 0.03 } } } }

// Neutral powder coat for the faceplate LIGHT MAP: Python multiplies the spec beige in,
// so flat panel areas land on the exact palette value.
#declare M_PowderWhite = material { texture {
  pigment { color rgb 0.80 }
  normal  { granite 0.045 scale 0.9 }
  finish  { ambient 0 diffuse 0.86 specular 0.07 roughness 0.09 } } }
