using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Mvc;

namespace ECommerce_API.Controllers;

[Authorize]
[Route("api/[controller]")]
[ApiController]
public class UsersController(IUserService userService) : ControllerBase
{
    private readonly IUserService _userService = userService;

    [HttpGet]
    public async Task<IActionResult> GetAllUsers(CancellationToken cancellationToken)
    {
        var users = await _userService.GetUsersAsync(cancellationToken);

        return !users.Any() ? NotFound("No users found") : Ok(users);
    }

    [HttpDelete("DeleteUserByID")]
    public async Task<IActionResult> DeleteUserByID(string id, CancellationToken cancellationToken)
    {
        bool isRemoved = await _userService.DeleteUserByIdAsync(id, cancellationToken);

        if (!isRemoved)
            return NotFound(new { message = $"User with ID {id} not found." });

        return Ok(new { message = $"User with ID {id} deleted successfully." });
    }


}
