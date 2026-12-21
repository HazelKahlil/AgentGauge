import React from "react";
import { Composition } from "remotion";
import { NousPromo, TOTAL_SECONDS } from "./Promo";

export const RemotionRoot: React.FC = () => {
  return (
    <Composition
      id="NousPromo"
      component={NousPromo}
      durationInFrames={TOTAL_SECONDS * 30}
      fps={30}
      width={1920}
      height={1080}
    />
  );
};
