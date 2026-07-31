import nextConfig from "eslint-config-next";

// eslint-config-next's default export is already a flat-config array as of
// this version — no FlatCompat/legacy eslintrc bridge needed.
const eslintConfig = [...nextConfig];

export default eslintConfig;
