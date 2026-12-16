import jetbrains.buildServer.configs.kotlin.AbsoluteId
import jetbrains.buildServer.configs.kotlin.BuildType
import jetbrains.buildServer.configs.kotlin.BuildTypeSettings
import jetbrains.buildServer.configs.kotlin.buildSteps.script

// Replace the three placeholder IDs before registering this build type in the project.
object PublishRetainedRock : BuildType({
    id("PublishRetainedRock")
    name = "Publish retained Rock build"
    type = BuildTypeSettings.Type.DEPLOYMENT

    vcs {
        root(AbsoluteId("CicdToolsVcsRoot"))
    }

    params {
        param("env.ROCK_CI_BUILD_TYPE_ID", "RockPipeline_BuildRock")
        param("env.ROCK_CI_TEAMCITY_URL", "%teamcity.serverUrl%")
        param("env.ROCK_CI_TEAMCITY_USER", "%system.teamcity.auth.userId%")
        param("env.ROCK_CI_TEAMCITY_PASSWORD", "%system.teamcity.auth.password%")
    }

    requirements {
        startsWith("teamcity.agent.jvm.os.name", "Windows")
    }

    dependencies {
        artifacts(AbsoluteId("RockPipeline")) {
            // The operator chooses the source run in the custom build dialog.
            buildRule = build("select-a-build")
            cleanDestination = true
            artifactRules = """
                +:**/manifest.json => retained-rock
                +:**/RockWeb.*.zip => retained-rock
            """.trimIndent()
        }
    }

    steps {
        script {
            name = "Publish the selected TeamCity build"
            scriptContent = """
                pwsh.exe -NoLogo -NoProfile -NonInteractive -File scripts/publish-teamcity-build.ps1 -DropDirectory retained-rock
            """.trimIndent()
        }
    }
})
