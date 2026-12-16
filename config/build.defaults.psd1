@{
    RockRepository = 'https://github.com/ValorousChurch/Rock'
    RockBranch = 'master'
    PackageId = 'RockWeb'
    NodeMajor = 24
    NpmMajor = 10
    DotNetSdkMajor = 9
    MinimumVisualStudio = '17.14'
    FrontendProjects = @(
        'Rock.Frontend.Styles'
        'Rock.JavaScript'
        'Rock.JavaScript.EditorJs'
        'Rock.JavaScript.Obsidian'
        'Rock.JavaScript.Obsidian.Blocks'
        'Rock.JavaScript.Obsidian.Reporting'
    )
}
