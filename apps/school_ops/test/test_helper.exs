ExUnit.start()

unless System.get_env("TCLMESH_ASSESSMENT_BACKEND") do
  ExUnit.configure(exclude: [:tclmesh_assessment])
end
