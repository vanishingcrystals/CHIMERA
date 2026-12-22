// controls.pov - RPM bat toggle (3 positions) and latching lens buttons.
// Declares:  WHICH  0 = toggle, 1 = DELTA button, 2 = BYPASS button
//            STATE  toggle: -1 = down (1200), 0 = centre (3600), 1 = up (7200)
//                   button: 0 = released/unlit, 1 = latched/lit
//            FRAME_MM render window
#version 3.7;
#include "common.inc"
#include "shapes.inc"
// Hardware-local materials (the shared surround is mid-grey, so mirror chrome reads dull here)
#declare M_Nickel = material { texture { pigment { color srgb <0.80,0.80,0.78> }
  finish { ambient 0 diffuse 0.58 specular 0.85 roughness 0.004 metallic 0.55 reflection { 0.16 metallic } brilliance 1.4 } } }
#declare M_Zinc = material { texture { pigment { color srgb <0.36,0.36,0.35> } normal { bumps 0.05 scale 0.04 }
  finish { ambient 0 diffuse 0.6 specular 0.3 roughness 0.03 metallic 0.4 } } }
#ifndef (WHICH)    #declare WHICH = 0; #end
#ifndef (STATE)    #declare STATE = 0; #end
#ifndef (FRAME_MM) #declare FRAME_MM = 22.3; #end
TopCam(<0,0,0>, FRAME_MM, FRAME_MM)
Lights(<0,0,0>)

#macro HexPrism(af, h)    // across-flats af, height h, standing along -z from z=0
  #local r = af/2/cos(radians(30));
  prism { linear_sweep linear_spline 0, h, 7,
    #for (i, 0, 6) #if (i > 0) , #end <r*cos(radians(60*i)), r*sin(radians(60*i))> #end
    rotate x*-90 }
#end

#if (WHICH = 0)
  // keyed lock washer, 5/16" hex nut, 1/4" threaded bushing
  difference { cylinder { <0,0,0>, <0,0,-0.6>, 5.6 } cylinder { <0,0,1>, <0,0,-1>, 3.3 } material { M_Zinc } }
  difference {
    intersection { object { HexPrism(7.94, 2.4) translate -z*0.6 }
                   cone { <0,0,-0.6>, 5.2, <0,0,-3.0>, 3.95 } }   // chamfered nut corners
    cylinder { <0,0,1>, <0,0,-4>, 3.25 }
    rotate z*12 material { M_Nickel } }
  difference {
    cylinder { <0,0,0>, <0,0,-4.4>, 3.15 }
    cylinder { <0,0,-3.6>, <0,0,-5>, 2.2 }
    #for (i, 0, 9) torus { 3.18, 0.12 rotate x*90 translate -z*(0.8 + 0.32*i) } #end
    material { M_Nickel } }
  // bat lever: pivots at the bushing mouth, tilts ±24° about the x axis
  union {
    sphere { <0,0,0>, 2.05 }                                  // pivot ball
    cone { <0,0,0>, 1.55, <0,0,-12.0>, 1.12 }
    sphere { <0,0,-12.0>, 1.36 scale <1,1,0.9> translate z*-0.25 }
    rotate x*(STATE*24)
    translate -z*4.0
    material { M_Nickel } }
#else
  // square bezel, black anodised, chamfered
  #declare Bz = 8.0;  #declare Cp = 6.0;
  #declare LIT = (STATE = 1);
  #declare CAP_TOP = (LIT ? -3.0 : -4.1);
  difference {
    object { Round_Box(<-Bz,-Bz,-2.1>, <Bz,Bz,0.3>, 0.55, 0) }
    box { <-Cp-0.35, -Cp-0.35, 1>, <Cp+0.35, Cp+0.35, -3> }
    material { M_Bezel } }
  // well floor
  box { <-Cp-0.4, -Cp-0.4, 0.5>, <Cp+0.4, Cp+0.4, 0.4> pigment { color srgb 0.05 } finish { ambient 0 diffuse 0.4 } }
  // lens cap: rounded square, frosted
  #if (WHICH = 1)
    #declare LensCol = (LIT ? <0.99, 0.92, 0.76> : <0.56, 0.545, 0.50>);   // unlit milky lens reads smoky
    #declare Glow = (LIT ? 0.72 : 0.0);
  #else
    #declare LensCol = (LIT ? <0.90, 0.06, 0.09> : <0.46, 0.09, 0.10>);
    #declare Glow = (LIT ? 0.80 : 0.0);
  #end
  superellipsoid { <0.16, 0.16> scale <Cp, Cp, 1.6> translate z*(CAP_TOP + 1.6)
    texture { pigment { color srgb LensCol }
              normal { bumps 0.06 scale 0.05 }
              finish { ambient 0 emission Glow diffuse (LIT ? 0.25 : 0.82) specular 0.35 roughness 0.03
                       reflection { 0.03 } } } }
#end
